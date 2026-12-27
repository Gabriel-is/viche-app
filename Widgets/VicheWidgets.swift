import AppIntents
import SwiftUI
import VicheKit
import WidgetKit

// The widgets read the snapshot the app writes (LocalStore, shared folder).
// They never fetch message bodies themselves; Mark read is the one write.

struct SnapshotEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
    var roomID: String?
}

enum SnapshotSource {
    static func load() -> WidgetSnapshot {
        LocalStore.shared().read(WidgetSnapshot.file, as: WidgetSnapshot.self) ?? WidgetSnapshot(signedIn: false)
    }

    /// The made-up data the gallery shows.
    static var sample: WidgetSnapshot {
        let now = Date()
        return WidgetSnapshot(signedIn: true, rooms: [
            .init(id: "a", title: "#family", kind: .channel, unread: 3, mentions: 1, muted: false, lastAuthor: "gideon", lastAuthorKind: .person,
                  lastPreview: "@gabe can you look at my fractions?", lastAt: now.addingTimeInterval(-420), headSeq: 10),
            .init(id: "b", title: "gideon", kind: .dm, unread: 2, mentions: 0, muted: false, lastAuthor: "gideon", lastAuthorKind: .person,
                  lastPreview: "Or 4:30", lastAt: now.addingTimeInterval(-1440), headSeq: 12),
            .init(id: "c", title: "#builds", kind: .channel, unread: 1, mentions: 0, muted: false, lastAuthor: "gabe/sam", lastAuthorKind: .agent,
                  lastPreview: "Night build status", lastAt: now.addingTimeInterval(-3600), headSeq: 14),
        ], pinnedCards: [.init(roomId: "c", roomTitle: "#builds", messageId: "m", author: "gabe/sam", card: Card(title: "Night build", blocks: [
            .status([CardStatusItem(label: "Morph", state: .ok), CardStatusItem(label: "Scrub", state: .warn, note: "2 failing")]),
            .progress(label: "Viche app", value: 7, max: 10),
        ]))])
    }
}

// MARK: Entities and intents

struct RoomEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Conversation"
    static var defaultQuery = RoomQuery()
    var id: String
    var title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct RoomQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [RoomEntity] {
        SnapshotSource.load().rooms.filter { identifiers.contains($0.id) }.map { RoomEntity(id: $0.id, title: $0.title) }
    }
    func suggestedEntities() async throws -> [RoomEntity] {
        SnapshotSource.load().rooms.map { RoomEntity(id: $0.id, title: $0.title) }
    }
}

struct PickRoomIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Conversation"
    static var description = IntentDescription("Show the latest message in one conversation.")
    @Parameter(title: "Conversation") var room: RoomEntity?
}

struct PickCardIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Pinned card"
    static var description = IntentDescription("Show a card pinned in a conversation, like an agent's status board.")
    @Parameter(title: "Conversation") var room: RoomEntity?
}

/// Mark read, from a widget. Clears the counts at once; the app sends it to
/// the server the next time it runs (or straight away, when the widget can
/// reach a still-fresh shared Keychain login; it never refreshes it).
struct MarkReadIntent: AppIntent {
    static var title: LocalizedStringResource = "Mark read"
    static var isDiscoverable = false
    @Parameter(title: "Conversation id") var roomID: String

    init() {}
    init(roomID: String) { self.roomID = roomID }

    func perform() async throws -> some IntentResult {
        let local = LocalStore.shared()
        var snap = SnapshotSource.load()
        guard let seq = snap.markRead(room: roomID) else { return .result() }
        local.write(WidgetSnapshot.file, snap)
        let keychain = KeychainStore()
        if let login = keychain.load(), !login.needsRefresh {
            // Never refreshes: the app owns the refresh token. A failure just leaves it for the app.
            let svc = HTTPService(tokens: TokenProvider(store: keychain, auth: AuthClient(), mayRefresh: false))
            if (try? await svc.markRead(room: roomID, seq: seq)) != nil {
                snap.pendingReads[roomID] = nil
                local.write(WidgetSnapshot.file, snap)
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

// MARK: Providers

struct AttentionProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: SnapshotSource.sample) }
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? SnapshotSource.sample : SnapshotSource.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        // The app reloads timelines whenever something changes; this is a safety net.
        completion(Timeline(entries: [SnapshotEntry(date: Date(), snapshot: SnapshotSource.load())], policy: .after(Date().addingTimeInterval(1800))))
    }
}

struct RoomProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: SnapshotSource.sample, roomID: "a") }
    func snapshot(for configuration: PickRoomIntent, in context: Context) async -> SnapshotEntry {
        context.isPreview ? placeholder(in: context) : SnapshotEntry(date: Date(), snapshot: SnapshotSource.load(), roomID: configuration.room?.id)
    }
    func timeline(for configuration: PickRoomIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        Timeline(entries: [SnapshotEntry(date: Date(), snapshot: SnapshotSource.load(), roomID: configuration.room?.id)], policy: .after(Date().addingTimeInterval(1800)))
    }
}

struct CardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: SnapshotSource.sample, roomID: "c") }
    func snapshot(for configuration: PickCardIntent, in context: Context) async -> SnapshotEntry {
        context.isPreview ? placeholder(in: context) : SnapshotEntry(date: Date(), snapshot: SnapshotSource.load(), roomID: configuration.room?.id)
    }
    func timeline(for configuration: PickCardIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        Timeline(entries: [SnapshotEntry(date: Date(), snapshot: SnapshotSource.load(), roomID: configuration.room?.id)], policy: .after(Date().addingTimeInterval(1800)))
    }
}

// MARK: Widgets

struct MentionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ai.my2b.viche.attention", provider: AttentionProvider()) { e in
            AttentionWidgetView(entry: e)
        }
        .configurationDisplayName("Mentions and unread")
        .description("Mentions, direct messages and threads waiting for you.")
        .supportedFamilies(attentionFamilies)
    }
    var attentionFamilies: [WidgetFamily] {
        #if os(iOS)
        return [.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #else
        return [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }
}

struct LatestInRoomWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ai.my2b.viche.room", intent: PickRoomIntent.self, provider: RoomProvider()) { e in
            RoomWidgetView(entry: e)
        }
        .configurationDisplayName("Latest in a conversation")
        .description("The newest message in the conversation you pick.")
        .supportedFamilies(roomFamilies)
    }
    var roomFamilies: [WidgetFamily] {
        #if os(iOS)
        return [.systemSmall, .systemMedium, .accessoryRectangular]
        #else
        return [.systemSmall, .systemMedium]
        #endif
    }
}

struct PinnedCardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ai.my2b.viche.card", intent: PickCardIntent.self, provider: CardProvider()) { e in
            CardWidgetView(entry: e)
        }
        .configurationDisplayName("Pinned card")
        .description("An agent's pinned card, like a status board.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

@main
struct VicheWidgetBundle: WidgetBundle {
    var body: some Widget {
        MentionsWidget()
        LatestInRoomWidget()
        PinnedCardWidget()
    }
}
