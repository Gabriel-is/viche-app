import SwiftUI

/// The widgets' contents. They live here (not in the extension) so tests can
/// draw them; the extension adds the Mark read intent and the links.
public enum WidgetSize: Sendable { case small, medium, large, circular, rectangular, inline }

public struct AttentionContent<Action: View>: View {
    @Environment(\.palette) var p
    let snap: WidgetSnapshot
    let size: WidgetSize
    let markRead: (WidgetSnapshot.RoomLine) -> Action

    public init(snap: WidgetSnapshot, size: WidgetSize, @ViewBuilder markRead: @escaping (WidgetSnapshot.RoomLine) -> Action) {
        self.snap = snap; self.size = size; self.markRead = markRead
    }

    public var body: some View {
        let rows = snap.attentionRooms
        if !snap.signedIn {
            WidgetMessage(text: "Sign in to Viche")
        } else if snap.settingUp {
            WidgetMessage(text: "Viche is being set up")
        } else {
            switch size {
            case .inline:
                Text(snap.totalMentions > 0 ? "\(snap.totalMentions) mentions · \(snap.totalUnread) unread" : "\(snap.totalUnread) unread in Viche")
            case .circular:
                VStack(spacing: 0) {
                    Image(systemName: snap.totalMentions > 0 ? "at" : "bubble.left")
                    Text("\(snap.totalMentions > 0 ? snap.totalMentions : snap.totalUnread)").font(.system(size: 18, weight: .semibold, design: .rounded))
                }
            case .rectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text(rows.first.map { "\($0.title)" } ?? "Viche").font(.headline).lineLimit(1)
                    Text(rows.first.flatMap { r in r.lastAuthor.map { "\($0): \(r.lastPreview ?? "")" } } ?? "All caught up")
                        .privacySensitive() // hidden on a locked Lock Screen
                        .font(.caption).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .small:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        MonoLabel("Viche")
                        Spacer()
                        if snap.totalMentions > 0 { CountBadge(snap.totalMentions, strong: true) }
                    }
                    Text("\(snap.totalUnread)").font(.system(size: 34, design: .serif)).foregroundStyle(p.text)
                    Text(snap.totalUnread == 1 ? "unread" : "unread").font(VFont.caption).foregroundStyle(p.secondary)
                    Spacer(minLength: 0)
                    if let r = rows.first {
                        Text(r.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(p.text).lineLimit(1)
                        Text(r.lastPreview ?? "").font(VFont.caption).foregroundStyle(p.secondary).lineLimit(2)
                            .privacySensitive() // hidden on a locked Lock Screen
                    } else {
                        Text("All caught up").font(VFont.caption).foregroundStyle(p.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .medium, .large:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        MonoLabel(snap.totalMentions > 0 ? "\(snap.totalMentions) \(snap.totalMentions == 1 ? "mention" : "mentions") · \(snap.totalUnread) unread" : "\(snap.totalUnread) unread")
                        Spacer()
                    }
                    if rows.isEmpty {
                        Spacer()
                        Text("All caught up").font(VFont.title).foregroundStyle(p.secondary)
                        Spacer()
                    }
                    ForEach(rows.prefix(size == .large ? 6 : 3)) { r in
                        Link(destination: DeepLink.room(r.id, thread: nil).url) {
                            HStack(alignment: .center, spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(r.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(p.text).lineLimit(1)
                                        if r.mentions > 0 { CountBadge(r.mentions, strong: true) } else { CountBadge(r.unread, strong: false) }
                                    }
                                    Text(r.lastAuthor.map { "\($0): \(r.lastPreview ?? "")" } ?? "")
                                        .font(VFont.caption).foregroundStyle(p.secondary).lineLimit(1)
                                        .privacySensitive()
                                }
                                Spacer(minLength: 4)
                                markRead(r)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

public struct RoomContent<Action: View>: View {
    @Environment(\.palette) var p
    let room: WidgetSnapshot.RoomLine?
    let size: WidgetSize
    let markRead: (WidgetSnapshot.RoomLine) -> Action

    public init(room: WidgetSnapshot.RoomLine?, size: WidgetSize, @ViewBuilder markRead: @escaping (WidgetSnapshot.RoomLine) -> Action) {
        self.room = room; self.size = size; self.markRead = markRead
    }

    public var body: some View {
        if let r = room {
            if size == .rectangular {
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.title).font(.headline).lineLimit(1)
                    Text("\(r.lastAuthor ?? ""): \(r.lastPreview ?? "")").font(.caption).lineLimit(2)
                        .privacySensitive() // hidden on a locked Lock Screen
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(r.title).font(.system(size: 15, design: .serif)).foregroundStyle(p.text).lineLimit(1)
                        Spacer()
                        if r.mentions > 0 { CountBadge(r.mentions, strong: true) } else if r.unread > 0 { CountBadge(r.unread, strong: false) }
                    }
                    if let a = r.lastAuthor {
                        HStack(spacing: 4) {
                            if r.lastAuthorKind == .agent { Image(systemName: "sparkle").font(.system(size: 10)).foregroundStyle(p.agent) }
                            Text(a).font(.system(size: 13, weight: .semibold)).foregroundStyle(r.lastAuthorKind == .agent ? p.agent : p.text)
                            if r.lastAuthorKind == .agent { Text("(claimed)").font(VFont.label).foregroundStyle(p.tertiary) }
                        }
                    }
                    Text(r.lastPreview ?? "No messages yet").font(VFont.meta).foregroundStyle(p.text).lineLimit(size == .small ? 3 : 2)
                        .privacySensitive() // hidden on a locked Lock Screen
                    Spacer(minLength: 0)
                    HStack {
                        if let at = r.lastAt { Text(RelativeTime.short(at)).font(VFont.caption).foregroundStyle(p.tertiary) }
                        Spacer()
                        if size != .small && r.unread > 0 { markRead(r) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            WidgetMessage(text: "Pick a conversation (edit the widget)")
        }
    }
}

public struct PinnedCardContent: View {
    @Environment(\.palette) var p
    let card: WidgetSnapshot.PinnedCard?
    let large: Bool
    public init(card: WidgetSnapshot.PinnedCard?, large: Bool = false) { self.card = card; self.large = large }
    public var body: some View {
        if let c = card {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    MonoLabel(c.roomTitle)
                    Spacer()
                    Text("\(c.author) (claimed)").font(VFont.label).foregroundStyle(p.tertiary)
                }
                CardView(card: c.card, compact: true, compactBlocks: large ? 8 : 3)
            }
        } else {
            WidgetMessage(text: "Pin an agent's card in a conversation to see it here")
        }
    }
}

struct WidgetMessage: View {
    @Environment(\.palette) var p
    let text: String
    var body: some View {
        Text(text).font(VFont.meta).foregroundStyle(p.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The small Mark read button look (the extension wraps it in an intent).
public struct MarkReadLabel: View {
    @Environment(\.palette) var p
    public init() {}
    public var body: some View {
        Image(systemName: "checkmark.circle").font(.system(size: 18)).foregroundStyle(p.accentText)
            .frame(width: 32, height: 32)
            .accessibilityLabel("Mark read")
    }
}
