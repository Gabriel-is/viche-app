import Foundation
import Observation
#if canImport(WidgetKit)
import WidgetKit
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// The app's state: who is signed in, the conversations, their messages,
/// the outbox and drafts. Views read it; every change goes through it.
@MainActor
@Observable
public final class VicheStore {
    public enum Phase: Equatable { case signedOut, loading, ready, settingUp }

    public private(set) var phase: Phase
    public private(set) var profile: Profile?
    public private(set) var rooms: [Room] = []
    public private(set) var messages: [String: [Message]] = [:]
    public private(set) var threads: [String: [Message]] = [:]
    public private(set) var members: [String: Members] = [:]
    public private(set) var directory: [Participant] = []
    public private(set) var pins: [String: [Message]] = [:]
    public private(set) var outbox: [PendingMessage] = []
    public private(set) var offline = false
    public var banner: String?
    public var drafts = Drafts()
    /// The conversation on screen (its messages are marked read as they arrive).
    public var visibleRoom: String?
    public var visibleThread: String?
    public var deepLink: DeepLink?

    public let service: VicheService
    let local: LocalStore
    let queue: SendQueue
    let secure: SecureStore?
    let auth: AuthClient?
    var cursor: String?
    var liveTask: Task<Void, Never>?
    var setupRetry: Task<Void, Never>?
    public var liveWaitSeconds = 25

    public init(service: VicheService, local: LocalStore, secure: SecureStore? = nil, auth: AuthClient? = nil, signedIn: Bool = true) {
        self.service = service
        self.local = local
        self.queue = SendQueue(store: local)
        self.secure = secure
        self.auth = auth
        self.phase = signedIn ? .loading : .signedOut
        if let c = local.read(Cache.file, as: Cache.self) {
            profile = c.profile; rooms = c.rooms; messages = c.messages
            if signedIn && !c.rooms.isEmpty { phase = .ready }
        }
        drafts = local.read(Drafts.file, as: Drafts.self) ?? Drafts()
        Task { outbox = await queue.items }
    }

    /// The live app: Keychain login, HTTP service, shared folder.
    public static func live() -> VicheStore {
        let secure = KeychainStore()
        let auth = AuthClient()
        let svc = HTTPService(tokens: TokenProvider(store: secure, auth: auth))
        return VicheStore(service: svc, local: .shared(), secure: secure, auth: auth, signedIn: secure.load() != nil)
    }

    /// Made-up data for tests, previews, UI tests and screenshots.
    public static func demo(mode: DemoService.Mode = .normal, directory: URL? = nil) -> VicheStore {
        let dir = directory ?? FileManager.default.temporaryDirectory.appendingPathComponent("viche-demo-\(UUID().uuidString)")
        return VicheStore(service: DemoService(mode: mode), local: LocalStore(directory: dir), signedIn: true)
    }

    // MARK: Sign-in

    public func signIn(email: String, password: String) async throws {
        guard let auth, let secure else { return }
        let s = try await auth.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password)
        try secure.save(s)
        phase = .loading
        await refresh()
    }

    static let apnsTokenKey = "viche.apnsToken"
    /// A device token whose sign-out unregister hasn't reached the server yet.
    static let staleTokenKey = "viche.apnsTokenToRemove"

    public func signOut() async {
        stopLive()
        await unregisterPush()
        if let secure, let auth, let s = secure.load() { await auth.signOut(s) }
        await forget()
    }

    /// Forget everything this person had on the device: login, outbox (memory
    /// and disk), drafts, cache, widgets. The next person starts clean.
    func forget() async {
        stopLive()
        // A dead login can't unregister (no token); remember to do it later.
        if let t = UserDefaults.standard.string(forKey: Self.apnsTokenKey) {
            UserDefaults.standard.set(t, forKey: Self.staleTokenKey)
            UserDefaults.standard.removeObject(forKey: Self.apnsTokenKey)
        }
        setupRetry?.cancel()
        secure?.clear()
        await queue.clear()
        local.wipe()
        rooms = []; messages = [:]; threads = [:]; members = [:]; pins = [:]; directory = []
        profile = nil; outbox = []; drafts = Drafts(); cursor = nil; visibleRoom = nil; visibleThread = nil
        phase = .signedOut
        writeWidgets()
        setBadge(0)
    }

    // MARK: Loading

    func handle(_ error: Error) {
        guard let e = error as? VicheError else { return }
        switch e {
        case .settingUp:
            phase = .settingUp
            scheduleSetupRetry()
        case .unauthorized:
            // The login is gone for good (a refresh was already tried): forget it all.
            if secure != nil && phase != .signedOut { phase = .signedOut; Task { await forget() } }
        case .offline:
            offline = true
            if phase == .loading { phase = rooms.isEmpty ? .loading : .ready }
        default:
            banner = e.userMessage
        }
    }

    func scheduleSetupRetry() {
        setupRetry?.cancel()
        setupRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Rooms (and the visible room's new messages) from the server.
    public func refresh() async {
        do {
            async let p = service.me()
            async let r = service.rooms()
            let (prof, list) = try await (p, r)
            profile = prof
            rooms = list
            offline = false
            if phase != .ready { phase = .ready }
            applyPendingWidgetReads()
            await retryStaleUnregister()
            await flushOutbox()
            if let v = visibleRoom { await loadNew(room: v) }
            persist()
        } catch { handle(error) }
    }

    public func room(_ id: String) -> Room? { rooms.first { $0.id == id } }

    /// Opens a conversation: cached messages at once, then the server's.
    public func open(room id: String) async {
        visibleRoom = id
        do {
            let page = try await service.messages(room: id, sinceSeq: nil, limit: 50)
            merge(page.messages, into: id)
            offline = false
            markVisibleRead()
            async let m = service.members(room: id)
            async let pinned = service.pins(room: id)
            members[id] = try await m
            pins[id] = (try? await pinned) ?? []
            if directory.isEmpty { directory = (try? await service.directory()) ?? [] }
            persist()
        } catch { handle(error) }
    }

    public func loadNew(room id: String) async {
        let since = messages[id]?.map(\.seq).max()
        do {
            let page = try await service.messages(room: id, sinceSeq: since, limit: 100)
            merge(page.messages, into: id)
            if visibleRoom == id { markVisibleRead() }
        } catch { handle(error) }
    }

    /// The thread sheet opened: it is now the one on screen.
    public func openThread(room: String, root: String) async {
        visibleThread = root
        await loadThread(room: room, root: root)
    }

    /// Refresh a thread's messages without changing which one is on screen.
    public func loadThread(room: String, root: String) async {
        do { threads[root] = try await service.thread(room: room, root: root) } catch { handle(error) }
    }

    func merge(_ new: [Message], into room: String) {
        var byID = Dictionary((messages[room] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for m in new { byID[m.id] = m }
        messages[room] = byID.values.filter(\.inMainTimeline).sorted { $0.seq < $1.seq }
        // Thread replies that arrived as updates.
        for m in new where m.threadRoot != nil {
            if var t = threads[m.threadRoot!] {
                t.removeAll { $0.id == m.id }; t.append(m); t.sort { $0.seq < $1.seq }; threads[m.threadRoot!] = t
            }
        }
    }

    /// Timeline for a room: confirmed messages plus the ones still in the outbox.
    public func timeline(room: String) -> [Message] { messages[room] ?? [] }
    public func pending(room: String, thread: String? = nil) -> [PendingMessage] {
        outbox.filter { $0.roomId == room && $0.threadRoot == thread }
    }

    // MARK: Reading

    func markVisibleRead() {
        guard let id = visibleRoom, let r = room(id) else { return }
        let head = (messages[id]?.map(\.seq).max() ?? 0)
        guard head > r.lastReadSeq || r.unread > 0 else { return }
        Task { await markRead(room: id, seq: max(head, r.headSeq)) }
    }

    public func markRead(room id: String, seq: Int) async {
        if let i = rooms.firstIndex(where: { $0.id == id }) {
            rooms[i].lastReadSeq = max(rooms[i].lastReadSeq, seq)
            rooms[i].unread = 0; rooms[i].mentionsUnread = 0
        }
        persist()
        do { try await service.markRead(room: id, seq: seq) } catch { handle(error) }
    }

    public var totalUnread: Int { rooms.reduce(0) { $0 + ($1.muted ? $1.mentionsUnread : $1.unread) } }

    // MARK: Sending

    public func send(_ text: String, room: String, thread: String? = nil, alsoToChannel: Bool = false) async {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let p = PendingMessage(roomId: room, body: body, threadRoot: thread, alsoToChannel: alsoToChannel)
        await queue.enqueue(p)
        drafts.set("", room: room, thread: thread)
        local.write(Drafts.file, drafts)
        outbox = await queue.items
        await flushOutbox()
    }

    public func flushOutbox() async {
        let r = await queue.flush(using: service)
        outbox = await queue.items
        if let b = r.blocked { if b == .offline { offline = true } else { handle(b) } }
        let rooms = Set(r.sent.map(\.0.roomId))
        for id in rooms { await loadNew(room: id) }
        for (p, _) in r.sent { if let t = p.threadRoot, threads[t] != nil { await loadThread(room: p.roomId, root: t) } }
        if !r.sent.isEmpty { offline = false }
    }

    public func retry(_ id: String) async { await queue.retry(id); outbox = await queue.items; await flushOutbox() }
    public func discard(_ id: String) async { await queue.remove(id); outbox = await queue.items }

    public func saveDraft(_ text: String, room: String, thread: String? = nil) {
        drafts.set(text, room: room, thread: thread)
        local.write(Drafts.file, drafts)
    }

    // MARK: Changing messages

    public func edit(_ m: Message, body: String) async {
        do { try await service.edit(room: m.roomId, message: m.id, body: body); await loadAfterChange(m) } catch { handle(error) }
    }

    public func delete(_ m: Message) async {
        do { try await service.delete(room: m.roomId, message: m.id); await loadAfterChange(m) } catch { handle(error) }
    }

    public func toggleReaction(_ m: Message, emoji: String) async {
        let on = !(m.reactions.first { $0.emoji == emoji }?.mine ?? false)
        do { try await service.react(room: m.roomId, message: m.id, emoji: emoji, on: on); await loadAfterChange(m) } catch { handle(error) }
    }

    public func togglePin(_ m: Message) async {
        do {
            try await service.pin(room: m.roomId, message: m.id, on: !m.pinned)
            pins[m.roomId] = try await service.pins(room: m.roomId)
            await loadAfterChange(m)
        } catch { handle(error) }
    }

    public func cardTap(_ m: Message, action: CardAction) async {
        do { try await service.cardAction(room: m.roomId, message: m.id, action: action); await loadAfterChange(m) } catch { handle(error) }
    }

    func loadAfterChange(_ m: Message) async {
        if let t = m.threadRoot ?? (threads[m.id] != nil ? m.id : nil) { await loadThread(room: m.roomId, root: t) }
        // Edits come back with a new seq, so "since" picks them up.
        await loadNew(room: m.roomId)
        persist()
    }

    public func search(_ q: String, room: String? = nil) async -> [SearchHit] {
        do { return try await service.search(query: q, room: room) } catch { handle(error); return [] }
    }

    public func startConversation(kind: RoomKind, name: String?, handles: [String]) async -> Room? {
        do {
            let r = try await service.createConversation(kind: kind, name: name, handles: handles)
            await refresh()
            return r
        } catch { handle(error); return nil }
    }

    public func loadDirectory() async {
        do { directory = try await service.directory() } catch { handle(error) }
    }

    /// Who can be @mentioned here: the room's people and agents, plus anyone's agents you know of.
    public func mentionCandidates(room: String) -> [Participant] {
        var seen = Set<String>()
        return ((members[room]?.everyone ?? []) + directory).filter { seen.insert($0.handle).inserted }
    }

    // MARK: Room switches

    public func setMuted(_ room: String, _ muted: Bool) async {
        if let i = rooms.firstIndex(where: { $0.id == room }) { rooms[i].muted = muted }
        do { try await service.setMuted(room: room, muted: muted) } catch { handle(error); await refresh() }
        persist()
    }

    public func setAgentsMayAnswer(_ room: String, _ on: Bool) async {
        guard self.room(room)?.role == .owner else { return }
        if let i = rooms.firstIndex(where: { $0.id == room }) { rooms[i].agentsMayAnswer = on }
        do { try await service.setAgentsMayAnswer(room: room, on: on) } catch { handle(error); await refresh() }
    }

    // MARK: Live

    /// Foreground: long-poll for new messages. Background: push takes over.
    public func startLive() {
        guard liveTask == nil, phase != .signedOut else { return }
        liveTask = Task { [weak self] in
            var backoff: UInt64 = 1
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let r = try await self.service.wait(cursor: self.cursor, timeoutSeconds: self.liveWaitSeconds)
                    self.cursor = r.cursor
                    backoff = 1
                    if self.offline { self.offline = false; await self.flushOutbox() }
                    if !r.events.isEmpty { await self.apply(r.events) }
                } catch is CancellationError {
                    return
                } catch {
                    self.handle(error)
                    if self.phase == .signedOut || self.phase == .settingUp { self.liveTask = nil; return }
                    try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
                    backoff = min(backoff * 2, 30)
                    if (error as? VicheError) == .offline { await self.refresh() }
                }
            }
        }
    }

    public func stopLive() { liveTask?.cancel(); liveTask = nil }

    func apply(_ events: [WaitEvent]) async {
        let rooms = Set(events.map(\.room))
        if let r = try? await service.rooms() { self.rooms = r }
        for id in rooms where messages[id] != nil || id == visibleRoom { await loadNew(room: id) }
        for e in events { if let t = e.threadRoot, t == visibleThread { await loadThread(room: e.room, root: t) } }
        persist()
    }

    // MARK: Notifications and deep links

    public func handle(url: URL) { if let d = DeepLink(url: url) { deepLink = d } }

    public func registerPush(token: Data, platform: Platform, environment: PushEnvironment) async {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hex, forKey: Self.apnsTokenKey)
        // Registering the same token under this login moves it off the last one (viche-push upserts on the token).
        if (try? await service.registerDevice(token: hex, platform: platform, environment: environment)) != nil,
           UserDefaults.standard.string(forKey: Self.staleTokenKey) == hex {
            UserDefaults.standard.removeObject(forKey: Self.staleTokenKey)
        }
    }

    /// Stop pushes to this device for the person signing out. If the server
    /// can't be reached, the token is remembered and removed on the next
    /// launch with a login (registerPush moves it anyway).
    func unregisterPush() async {
        guard let t = UserDefaults.standard.string(forKey: Self.apnsTokenKey) else { return }
        UserDefaults.standard.removeObject(forKey: Self.apnsTokenKey)
        if (try? await service.unregisterDevice(token: t)) == nil { UserDefaults.standard.set(t, forKey: Self.staleTokenKey) }
    }

    /// Retry a sign-out unregister that didn't get through.
    func retryStaleUnregister() async {
        guard let t = UserDefaults.standard.string(forKey: Self.staleTokenKey),
              t != UserDefaults.standard.string(forKey: Self.apnsTokenKey) else { return }
        if (try? await service.unregisterDevice(token: t)) != nil { UserDefaults.standard.removeObject(forKey: Self.staleTokenKey) }
    }

    /// The notification's "Reply" action: queued like any message, so it is never lost.
    public func reply(fromNotification room: String, thread: String?, text: String) async {
        await send(text, room: room, thread: thread)
    }

    // MARK: Saving

    func persist() {
        local.write(Cache.file, Cache(profile: profile, rooms: rooms, messages: messages).trimmed())
        writeWidgets()
        setBadge(totalUnread)
    }

    func writeWidgets() {
        var snap = WidgetSnapshot.make(rooms: rooms, pinned: pins, signedIn: phase != .signedOut, settingUp: phase == .settingUp)
        // Keep pinned cards from rooms not opened this launch.
        if let old = local.read(WidgetSnapshot.file, as: WidgetSnapshot.self) {
            let have = Set(snap.pinnedCards.map(\.messageId))
            snap.pinnedCards += old.pinnedCards.filter { c in !have.contains(c.messageId) && pins[c.roomId] == nil && rooms.contains { $0.id == c.roomId } }
            snap.pendingReads = old.pendingReads.filter { id, seq in (room(id)?.lastReadSeq ?? 0) < seq }
        }
        guard snap != local.read(WidgetSnapshot.file, as: WidgetSnapshot.self) else { return }
        local.write(WidgetSnapshot.file, snap)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// Mark-read taps made in a widget, sent once the app runs.
    func applyPendingWidgetReads() {
        guard let snap = local.read(WidgetSnapshot.file, as: WidgetSnapshot.self) else { return }
        for (room, seq) in snap.pendingReads where (self.room(room)?.lastReadSeq ?? 0) < seq {
            Task { await markRead(room: room, seq: seq) }
        }
    }

    func setBadge(_ n: Int) {
        #if canImport(UserNotifications)
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().setBadgeCount(n) { _ in }
        }
        #endif
    }
}
