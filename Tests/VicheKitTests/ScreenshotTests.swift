#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import VicheKit

/// Mac "screenshots" without a window on anyone's screen: the real views,
/// with made-up demo data, drawn into a window that is never shown.
/// Writes PNGs only when VICHE_SHOTS (a folder) is set; otherwise it just
/// checks that every screen draws.
@MainActor
final class ScreenshotTests: XCTestCase {
    var outDir: URL? {
        ProcessInfo.processInfo.environment["VICHE_SHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    func render<V: View>(_ view: V, size: CGSize, name: String, dark: Bool = false, settle: Double = 1.2) async throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
        // Let tasks run and SwiftUI lay out.
        let end = Date().addingTimeInterval(settle)
        while Date() < end {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 5_000, "\(name) drew something")
        window.contentView = nil
        if let dir = outDir {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: dir.appendingPathComponent("\(name).png"))
        }
    }

    func demoStore(_ mode: DemoService.Mode = .normal) async -> VicheStore {
        let s = VicheStore.demo(mode: mode)
        await s.refresh()
        return s
    }

    func testMacMainWindow() async throws {
        let store = await demoStore()
        await store.open(room: "11111111-0000-4000-8000-000000000001")
        let view = MacShot(store: store, room: "11111111-0000-4000-8000-000000000001")
        try await render(view, size: CGSize(width: 1100, height: 720), name: "mac-family")
        try await render(view.modifier(Themed(.dark)), size: CGSize(width: 1100, height: 720), name: "mac-family-dark", dark: true)
    }

    func testMacCardsRoom() async throws {
        let store = await demoStore()
        await store.open(room: "11111111-0000-4000-8000-000000000003")
        try await render(MacShot(store: store, room: "11111111-0000-4000-8000-000000000003"), size: CGSize(width: 1100, height: 720), name: "mac-builds-cards")
    }

    func testMacSetupState() async throws {
        let store = await demoStore(.settingUp)
        XCTAssertEqual(store.phase, .settingUp)
        try await render(SetupStateView(store: store).modifier(Themed(.parchment)), size: CGSize(width: 800, height: 520), name: "mac-setting-up")
    }

    func testMacAgentTraffic() async throws {
        let store = await demoStore()
        try await render(NavigationStack { AgentTrafficView(store: store) }.modifier(Themed(.parchment)), size: CGSize(width: 640, height: 640), name: "mac-agent-traffic")
    }

    func testMacRoomSettings() async throws {
        let store = await demoStore()
        try await render(NavigationStack { RoomSettingsView(store: store, roomID: "11111111-0000-4000-8000-000000000001") }.modifier(Themed(.parchment)),
                         size: CGSize(width: 620, height: 900), name: "mac-room-settings", settle: 1.5)
    }

    func testWidgets() async throws {
        let store = await demoStore()
        await store.open(room: "11111111-0000-4000-8000-000000000003")
        let snap = WidgetSnapshot.make(rooms: store.rooms, pinned: store.pins, signedIn: true, settingUp: false)
        let tiles = HStack(alignment: .top, spacing: 24) {
            WidgetTile(width: 170) { AttentionContent(snap: snap, size: .small) { _ in MarkReadLabel() } }
            WidgetTile(width: 364) { AttentionContent(snap: snap, size: .medium) { _ in MarkReadLabel() } }
            WidgetTile(width: 364) { RoomContent(room: snap.rooms.first { $0.id == "11111111-0000-4000-8000-000000000001" }, size: .medium) { _ in MarkReadLabel() } }
            WidgetTile(width: 364) { PinnedCardContent(card: snap.pinnedCards.first) }
        }
        .padding(30)
        .background(Color(hex: 0x6b7f8f))
        try await render(tiles.modifier(Themed(.parchment)), size: CGSize(width: 1400, height: 230), name: "widgets")
        try await render(tiles.modifier(Themed(.dark)), size: CGSize(width: 1400, height: 230), name: "widgets-dark", dark: true)
    }
}

/// The Mac window's layout: sidebar plus the open conversation.
struct MacShot: View {
    let store: VicheStore
    let room: String
    @State var sel: String?
    @State var thread: ThreadRef?
    @State var a = false
    @State var b = false
    var body: some View {
        NavigationSplitView {
            RoomListView(store: store, selection: Binding(get: { sel ?? room }, set: { sel = $0 }), showSettings: $a, showTraffic: $b)
                .navigationSplitViewColumnWidth(280)
        } detail: {
            NavigationStack { RoomView(store: store, roomID: room, threadRoot: $thread) }
        }
        .modifier(Themed(.system))
    }
}

struct WidgetTile<C: View>: View {
    @Environment(\.palette) var p
    let width: CGFloat
    let content: C
    init(width: CGFloat, @ViewBuilder _ c: () -> C) { self.width = width; content = c() }
    var body: some View {
        content.padding(16).frame(width: width, height: 170)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(p.bg))
    }
}
#endif
