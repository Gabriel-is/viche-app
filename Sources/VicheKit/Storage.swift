import Foundation

/// Files the app keeps for offline reading, the send queue, drafts and the
/// widgets. In the shared app-group folder when the build has one, else the
/// app's own Application Support. Never holds the login (that is Keychain only).
public final class LocalStore: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public static func shared() -> LocalStore {
        let fm = FileManager.default
        // On the Mac this returns a folder even when the build isn't entitled
        // to it, so check that it can really be written before using it.
        if let group = fm.containerURL(forSecurityApplicationGroupIdentifier: VicheConfig.appGroup) {
            let dir = group.appendingPathComponent("Viche", isDirectory: true)
            let probe = dir.appendingPathComponent(".probe")
            if (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
               (try? Data().write(to: probe)) != nil {
                try? fm.removeItem(at: probe)
                return LocalStore(directory: dir)
            }
        }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        return LocalStore(directory: base.appendingPathComponent("Viche", isDirectory: true))
    }

    func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    public func read<T: Decodable>(_ name: String, as: T.Type = T.self) -> T? {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? VicheJSON.decoder().decode(T.self, from: data)
    }

    public func write<T: Encodable>(_ name: String, _ value: T) {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? VicheJSON.encoder().encode(value) else { return }
        try? data.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func remove(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url(name))
    }

    /// Sign-out: forget everything kept on this device.
    public func wipe() {
        lock.lock(); defer { lock.unlock() }
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for i in items { try? FileManager.default.removeItem(at: i) }
    }
}

/// The offline copy of rooms and recent messages.
public struct Cache: Codable, Sendable {
    public static let file = "cache.json"
    public static let keepPerRoom = 200

    public var profile: Profile?
    public var rooms: [Room]
    public var messages: [String: [Message]]
    public var savedAt: Date

    public init(profile: Profile? = nil, rooms: [Room] = [], messages: [String: [Message]] = [:], savedAt: Date = Date()) {
        self.profile = profile; self.rooms = rooms; self.messages = messages; self.savedAt = savedAt
    }

    public func trimmed() -> Cache {
        var c = self
        c.messages = c.messages.mapValues { Array($0.suffix(Cache.keepPerRoom)) }
        return c
    }
}

/// A message written while offline (or not yet confirmed). The client_msg_id
/// makes resending safe: the server returns the first copy on a retry.
public struct PendingMessage: Codable, Hashable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case queued, sending, failed }
    public var id: String // client_msg_id
    public var roomId: String
    public var body: String
    public var threadRoot: String?
    public var alsoToChannel: Bool
    public var createdAt: Date
    public var attempts: Int
    public var state: State
    public var failure: String?

    public init(id: String = UUID().uuidString.lowercased(), roomId: String, body: String, threadRoot: String? = nil,
                alsoToChannel: Bool = false, createdAt: Date = Date(), attempts: Int = 0, state: State = .queued, failure: String? = nil) {
        self.id = id; self.roomId = roomId; self.body = body; self.threadRoot = threadRoot
        self.alsoToChannel = alsoToChannel; self.createdAt = createdAt; self.attempts = attempts; self.state = state; self.failure = failure
    }
}

/// Sends queued messages in order, one room at a time, keeping them until the
/// server confirms. Network trouble leaves them queued; a refusal (too long,
/// looks like a secret, viewer) marks them failed for the person to fix.
public actor SendQueue {
    public static let file = "outbox.json"
    let store: LocalStore
    public private(set) var items: [PendingMessage]
    private var flushing = false

    public init(store: LocalStore) {
        self.store = store
        self.items = store.read(SendQueue.file, as: [PendingMessage].self) ?? []
        // Anything "sending" when the app died is queued again.
        for i in items.indices where items[i].state == .sending { items[i].state = .queued }
    }

    func save() { store.write(SendQueue.file, items) }

    @discardableResult
    public func enqueue(_ p: PendingMessage) -> PendingMessage {
        items.append(p); save(); return p
    }

    public func remove(_ id: String) { items.removeAll { $0.id == id }; save() }

    public func retry(_ id: String) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].state = .queued; items[i].failure = nil; save() }
    }

    public struct FlushResult: Sendable {
        public var sent: [(PendingMessage, SendResult)]
        public var failed: [PendingMessage]
        public var blocked: VicheError?
    }

    /// Sign-out: drop everything queued (it belongs to the person leaving).
    public func clear() { items = []; save() }

    /// Tries everything queued, oldest first, including messages queued while
    /// it runs. Stops at the first network problem (everything after it would
    /// fail the same way).
    public func flush(using service: VicheService) async -> FlushResult {
        var result = FlushResult(sent: [], failed: [], blocked: nil)
        guard !flushing else { return result }
        flushing = true
        defer { flushing = false }
        while let p = items.first(where: { $0.state == .queued }) {
            guard let i = items.firstIndex(where: { $0.id == p.id }) else { continue }
            items[i].state = .sending; items[i].attempts += 1; save()
            do {
                let r = try await service.send(room: p.roomId, body: p.body, clientMsgID: p.id, threadRoot: p.threadRoot, alsoToChannel: p.alsoToChannel)
                items.removeAll { $0.id == p.id }; save()
                result.sent.append((p, r))
            } catch let e as VicheError {
                guard let j = items.firstIndex(where: { $0.id == p.id }) else { continue }
                if e.isRetryable || e == .unauthorized || { if case .settingUp = e { return true }; return false }() {
                    items[j].state = .queued; save()
                    result.blocked = e
                    break
                }
                items[j].state = .failed; items[j].failure = e.userMessage; save()
                result.failed.append(items[j])
            } catch {
                if let j = items.firstIndex(where: { $0.id == p.id }) { items[j].state = .queued; save() }
                result.blocked = .offline
                break
            }
        }
        return result
    }
}

/// Unsent text per conversation and per thread, kept across launches.
public struct Drafts: Codable, Sendable {
    public static let file = "drafts.json"
    public var text: [String: String] = [:]
    public init() {}

    public static func key(room: String, thread: String?) -> String { thread.map { "\(room):\($0)" } ?? room }

    public func get(room: String, thread: String? = nil) -> String { text[Drafts.key(room: room, thread: thread)] ?? "" }

    public mutating func set(_ value: String, room: String, thread: String? = nil) {
        let k = Drafts.key(room: room, thread: thread)
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text[k] = nil } else { text[k] = value }
    }

    public func has(room: String) -> Bool { text.keys.contains { $0 == room || $0.hasPrefix(room + ":") } }
}

/// What the widgets show, written by the app whenever rooms change.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public static let file = "widget.json"

    public struct RoomLine: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        public var kind: RoomKind
        public var unread: Int
        public var mentions: Int
        public var muted: Bool
        public var lastAuthor: String?
        public var lastAuthorKind: AuthorKind?
        public var lastPreview: String?
        public var lastAt: Date?
        public var headSeq: Int = 0

        public init(id: String, title: String, kind: RoomKind, unread: Int, mentions: Int, muted: Bool, lastAuthor: String?,
                    lastAuthorKind: AuthorKind?, lastPreview: String?, lastAt: Date?, headSeq: Int = 0) {
            self.id = id; self.title = title; self.kind = kind; self.unread = unread; self.mentions = mentions; self.muted = muted
            self.lastAuthor = lastAuthor; self.lastAuthorKind = lastAuthorKind; self.lastPreview = lastPreview; self.lastAt = lastAt
            self.headSeq = headSeq
        }
    }

    public struct PinnedCard: Codable, Sendable, Equatable {
        public var roomId: String
        public var roomTitle: String
        public var messageId: String
        public var author: String
        public var card: Card

        public init(roomId: String, roomTitle: String, messageId: String, author: String, card: Card) {
            self.roomId = roomId; self.roomTitle = roomTitle; self.messageId = messageId; self.author = author; self.card = card
        }
    }

    public var signedIn: Bool
    public var settingUp: Bool
    public var updatedAt: Date
    public var rooms: [RoomLine]
    public var pinnedCards: [PinnedCard]
    /// Mark-read taps made in a widget while the app wasn't running: room id -> seq.
    public var pendingReads: [String: Int]

    public init(signedIn: Bool, settingUp: Bool = false, updatedAt: Date = Date(), rooms: [RoomLine] = [], pinnedCards: [PinnedCard] = [], pendingReads: [String: Int] = [:]) {
        self.signedIn = signedIn; self.settingUp = settingUp; self.updatedAt = updatedAt; self.rooms = rooms
        self.pinnedCards = pinnedCards; self.pendingReads = pendingReads
    }

    public static func make(rooms: [Room], pinned: [String: [Message]], signedIn: Bool, settingUp: Bool) -> WidgetSnapshot {
        // Signed out: nothing of the last person's conversations stays on the widgets.
        guard signedIn else { return WidgetSnapshot(signedIn: false) }
        let lines = rooms.filter { !$0.archived }.map { r in
            RoomLine(id: r.id, title: r.title, kind: r.kind, unread: r.unread, mentions: r.mentionsUnread, muted: r.muted,
                     lastAuthor: r.lastMessage?.authorHandle, lastAuthorKind: r.lastMessage?.authorKind,
                     lastPreview: r.lastMessage.map { SafeText.preview($0.preview, limit: 120) }, lastAt: r.lastMessage?.createdAt, headSeq: r.headSeq)
        }
        var cards: [PinnedCard] = []
        for r in rooms {
            for m in pinned[r.id] ?? [] where m.card != nil && !m.deleted {
                cards.append(PinnedCard(roomId: r.id, roomTitle: r.title, messageId: m.id, author: m.authorHandle, card: m.card!))
            }
        }
        return WidgetSnapshot(signedIn: signedIn, settingUp: settingUp, rooms: lines, pinnedCards: Array(cards.prefix(10)))
    }

    /// The mentions-and-unread widget: rooms with mentions first, then DMs, then unread; muted last.
    public var attentionRooms: [RoomLine] {
        rooms.filter { $0.unread > 0 || $0.mentions > 0 }.sorted { a, b in
            func rank(_ r: RoomLine) -> Int {
                if r.mentions > 0 { return 0 }
                if r.kind == .dm && !r.muted { return 1 }
                return r.muted ? 3 : 2
            }
            return rank(a) != rank(b) ? rank(a) < rank(b) : (a.lastAt ?? .distantPast) > (b.lastAt ?? .distantPast)
        }
    }

    /// A widget's Mark read tap: clear the room's counts now, and remember it
    /// for the app (or send it straight away when the widget can).
    public mutating func markRead(room: String) -> Int? {
        guard let i = rooms.firstIndex(where: { $0.id == room }) else { return nil }
        let seq = rooms[i].headSeq
        rooms[i].unread = 0; rooms[i].mentions = 0
        pendingReads[room] = max(pendingReads[room] ?? 0, seq)
        return seq
    }

    public var totalUnread: Int { rooms.filter { !$0.muted }.reduce(0) { $0 + $1.unread } + rooms.filter(\.muted).reduce(0) { $0 + $1.mentions } }
    public var totalMentions: Int { rooms.reduce(0) { $0 + $1.mentions } }
}

/// viche://room/<id>[/thread/<root>] and viche://traffic
public enum DeepLink: Equatable, Sendable {
    case room(String, thread: String?)
    case traffic

    public var url: URL {
        switch self {
        case .room(let id, let t): return URL(string: "\(VicheConfig.urlScheme)://room/\(id)" + (t.map { "/thread/\($0)" } ?? ""))!
        case .traffic: return URL(string: "\(VicheConfig.urlScheme)://traffic")!
        }
    }

    public init?(url: URL) {
        guard url.scheme == VicheConfig.urlScheme else { return nil }
        let parts = [url.host].compactMap { $0 } + url.pathComponents.filter { $0 != "/" }
        let idRE = try! NSRegularExpression(pattern: "^[A-Za-z0-9-]{1,64}$")
        func ok(_ s: String) -> Bool { idRE.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
        if parts == ["traffic"] { self = .traffic; return }
        guard parts.count >= 2, parts[0] == "room", ok(parts[1]) else { return nil }
        if parts.count == 4, parts[2] == "thread", ok(parts[3]) { self = .room(parts[1], thread: parts[3]); return }
        guard parts.count == 2 else { return nil }
        self = .room(parts[1], thread: nil)
    }
}
