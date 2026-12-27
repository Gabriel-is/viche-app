import AppIntents
import SwiftUI
import VicheKit
import WidgetKit

extension WidgetFamily {
    var size: WidgetSize {
        switch self {
        case .systemSmall: return .small
        case .systemLarge, .systemExtraLarge: return .large
        #if os(iOS)
        case .accessoryCircular: return .circular
        case .accessoryRectangular: return .rectangular
        case .accessoryInline: return .inline
        #endif
        default: return .medium
        }
    }
}

/// Parchment (or the warm dark) behind every Home Screen / desktop widget.
struct WidgetChrome<Content: View>: View {
    @Environment(\.colorScheme) var scheme
    @Environment(\.widgetFamily) var family
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        let p = Palette.forScheme(scheme)
        content
            .environment(\.palette, p)
            .containerBackground(for: .widget) {
                if family.size == .small || family.size == .medium || family.size == .large { p.bg } else { Color.clear }
            }
    }
}

struct MarkReadButton: View {
    let room: WidgetSnapshot.RoomLine
    var body: some View {
        Button(intent: MarkReadIntent(roomID: room.id)) { MarkReadLabel() }.buttonStyle(.plain)
    }
}

struct AttentionWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: SnapshotEntry
    var body: some View {
        WidgetChrome {
            AttentionContent(snap: entry.snapshot, size: family.size) { MarkReadButton(room: $0) }
        }
        .widgetURL(entry.snapshot.attentionRooms.first.map { DeepLink.room($0.id, thread: nil).url })
    }
}

struct RoomWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: SnapshotEntry
    var room: WidgetSnapshot.RoomLine? {
        entry.snapshot.rooms.first { $0.id == entry.roomID } ?? (entry.roomID == nil ? entry.snapshot.rooms.first : nil)
    }
    var body: some View {
        WidgetChrome {
            RoomContent(room: room, size: family.size) { MarkReadButton(room: $0) }
        }
        .widgetURL(room.map { DeepLink.room($0.id, thread: nil).url })
    }
}

struct CardWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: SnapshotEntry
    var card: WidgetSnapshot.PinnedCard? {
        entry.snapshot.pinnedCards.first { entry.roomID == nil || $0.roomId == entry.roomID }
    }
    var body: some View {
        WidgetChrome { PinnedCardContent(card: card, large: family.size == .large) }
            .widgetURL(card.map { DeepLink.room($0.roomId, thread: nil).url })
    }
}
