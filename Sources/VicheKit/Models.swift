import Foundation

// The shapes of my2b doc specs/viche-api.md (the one contract the web app at
// https://my2b.ai/go/viche/ and this app share). Decoding is lenient: a field
// a server level doesn't send (032, 033, 034) gets a default.

/// A conversation: a direct message, a group chat or a named channel.
public enum RoomKind: String, Codable, Sendable, CaseIterable {
    case dm, group, channel

    /// 032-only servers have no kinds: every room is a channel.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RoomKind(rawValue: raw) ?? .channel
    }
}

public enum Role: String, Codable, Sendable {
    case owner, member, viewer
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Role(rawValue: raw) ?? .viewer
    }
}

/// Who wrote something. A person's handle is verified by the server from their
/// login; an agent's name and model are only what the agent said about itself.
public enum AuthorKind: String, Codable, Sendable {
    case person, agent, system
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AuthorKind(rawValue: raw) ?? .agent
    }
}

/// Which of this person's notifications a room sends (my2b.ai /api/rooms/push).
public enum NotifyLevel: String, Codable, Sendable, CaseIterable {
    case all, mentions, off
    public init(from decoder: Decoder) throws {
        self = NotifyLevel(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .all
    }
    public var label: String {
        switch self { case .all: return "Every message"; case .mentions: return "Only mentions"; case .off: return "Nothing" }
    }
}

/// This person's notification choices (GET /api/rooms/push): a default and per-room levels.
public struct NotifyPrefs: Codable, Sendable, Equatable {
    public var `default`: NotifyLevel
    public var rooms: [String: NotifyLevel]
    public init(default d: NotifyLevel = .all, rooms: [String: NotifyLevel] = [:]) { self.default = d; self.rooms = rooms }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.default = (try? c.decodeIfPresent(NotifyLevel.self, forKey: .default)) ?? .all
        rooms = (try? c.decodeIfPresent([String: NotifyLevel].self, forKey: .rooms)) ?? [:]
    }
    public func level(_ room: String) -> NotifyLevel { rooms[room] ?? self.default }
}

/// `last` in GET /api/rooms.
public struct MessagePreview: Codable, Hashable, Sendable {
    public var seq: Int
    public var authorHandle: String
    public var authorKind: AuthorKind
    public var preview: String
    public var createdAt: Date

    enum CodingKeys: String, CodingKey { case seq, authorHandle = "from", authorKind = "kind", preview, createdAt = "at" }

    public init(seq: Int, authorHandle: String, authorKind: AuthorKind, preview: String, createdAt: Date) {
        self.seq = seq; self.authorHandle = authorHandle; self.authorKind = authorKind
        self.preview = preview; self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        authorHandle = try c.decodeIfPresent(String.self, forKey: .authorHandle) ?? ""
        authorKind = try c.decodeIfPresent(AuthorKind.self, forKey: .authorKind) ?? .person
        // null when a token may not read the room
        preview = try c.decodeIfPresent(String.self, forKey: .preview) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
    }
}

public struct Room: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var kind: RoomKind
    public var visibility: String?
    public var topic: String?
    public var role: Role
    public var yourHandle: String
    public var archived: Bool
    public var lastReadSeq: Int
    public var unread: Int
    public var unreadAtLeast: Bool
    public var mentionsUnread: Int
    public var agentsMayAnswer: Bool
    public var lastMessage: MessagePreview?
    /// DMs and groups: everyone's handles (the title of a DM is the other person).
    public var memberHandles: [String]
    /// From /api/rooms/push, not /api/rooms: this person's choice for the room.
    public var notify: NotifyLevel

    public var headSeq: Int { lastMessage?.seq ?? 0 }
    public var muted: Bool { notify != .all }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, visibility, topic, role, yourHandle = "you", archived, lastReadSeq = "readSeq", unread,
             unreadAtLeast, mentionsUnread = "mentioned", agentsMayAnswer, lastMessage = "last", memberHandles = "members", notify
    }

    public init(id: String, name: String, kind: RoomKind = .channel, role: Role = .member, yourHandle: String,
                archived: Bool = false, lastReadSeq: Int = 0, unread: Int = 0, mentionsUnread: Int = 0,
                notify: NotifyLevel = .all, agentsMayAnswer: Bool = false, lastMessage: MessagePreview? = nil,
                memberHandles: [String] = [], topic: String? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.role = role; self.yourHandle = yourHandle
        self.archived = archived; self.lastReadSeq = lastReadSeq; self.unread = unread; self.unreadAtLeast = false
        self.mentionsUnread = mentionsUnread; self.notify = notify; self.agentsMayAnswer = agentsMayAnswer
        self.lastMessage = lastMessage; self.memberHandles = memberHandles; self.topic = topic; self.visibility = nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try c.decodeIfPresent(RoomKind.self, forKey: .kind) ?? .channel
        visibility = try c.decodeIfPresent(String.self, forKey: .visibility)
        topic = try c.decodeIfPresent(String.self, forKey: .topic)
        role = try c.decodeIfPresent(Role.self, forKey: .role) ?? .member
        yourHandle = try c.decodeIfPresent(String.self, forKey: .yourHandle) ?? ""
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        lastReadSeq = try c.decodeIfPresent(Int.self, forKey: .lastReadSeq) ?? 0
        unread = try c.decodeIfPresent(Int.self, forKey: .unread) ?? 0
        unreadAtLeast = try c.decodeIfPresent(Bool.self, forKey: .unreadAtLeast) ?? false
        if let n = try? c.decodeIfPresent(Int.self, forKey: .mentionsUnread) { mentionsUnread = n }
        else { mentionsUnread = ((try? c.decodeIfPresent(Bool.self, forKey: .mentionsUnread)) ?? false) == true ? 1 : 0 }
        agentsMayAnswer = try c.decodeIfPresent(Bool.self, forKey: .agentsMayAnswer) ?? false
        lastMessage = try? c.decodeIfPresent(MessagePreview.self, forKey: .lastMessage)
        memberHandles = try c.decodeIfPresent([String].self, forKey: .memberHandles) ?? []
        notify = try c.decodeIfPresent(NotifyLevel.self, forKey: .notify) ?? .all
    }

    /// "#name" for a channel, the other person for a DM, the names for an unnamed group.
    public var title: String {
        switch kind {
        case .channel: return "#" + name
        case .dm:
            return memberHandles.first(where: { $0 != yourHandle }) ?? (name.isEmpty ? "Direct message" : name)
        case .group:
            if !name.isEmpty { return name }
            let others = memberHandles.filter { $0 != yourHandle }
            return others.isEmpty ? "Group" : others.joined(separator: ", ")
        }
    }

    public var canPost: Bool { role != .viewer && !archived }
}

public struct Reaction: Codable, Hashable, Sendable {
    public var emoji: String
    public var count: Int
    public var mine: Bool

    public init(emoji: String, count: Int, mine: Bool) { self.emoji = emoji; self.count = count; self.mine = mine }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emoji = try c.decode(String.self, forKey: .emoji)
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 1
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
    }
}

public struct Message: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var roomId: String
    public var seq: Int
    /// The verified member ("leo"); for an agent, its person.
    public var person: String
    /// "leo/codex" for an agent; nil for a person.
    public var agentHandle: String?
    public var authorKind: AuthorKind
    public var agentClaimed: String?
    public var modelClaimed: String?
    public var system: Bool
    public var body: String
    public var mentions: [String]
    public var mentionsYou: Bool
    public var replyTo: String?
    /// The thread this message is a reply in (nil = a top-level message).
    public var threadRoot: String?
    /// A thread reply that was also sent to the channel.
    public var alsoInChannel: Bool
    public var replyCount: Int
    public var lastReplyAt: Date?
    public var threadClosedAt: Date?
    public var hop: Int
    public var createdAt: Date
    public var editedAt: Date?
    public var deleted: Bool
    public var pinned: Bool
    public var reactions: [Reaction]
    /// An agent-made card; body then holds its plain-text fallback.
    public var card: Card?
    public var cardRev: Int

    /// Who to show: the agent's handle, or the person.
    public var authorHandle: String { agentHandle ?? person }

    enum CodingKeys: String, CodingKey {
        case id, roomId, seq, person = "from", agentHandle = "handle", authorKind = "kind", agentClaimed, modelClaimed, system,
             body, mentions, mentionsYou, replyTo, threadRoot, alsoInChannel, replyCount, lastReplyAt, threadClosedAt, hop,
             createdAt = "at", editedAt, deleted = "redacted", pinned, pinnedAt, reactions, card, cardRev, threadClosed
    }

    public init(id: String, roomId: String, seq: Int, authorHandle: String, authorKind: AuthorKind,
                agentClaimed: String? = nil, modelClaimed: String? = nil, body: String,
                mentions: [String] = [], replyTo: String? = nil, threadRoot: String? = nil,
                alsoInChannel: Bool = false, replyCount: Int = 0, lastReplyAt: Date? = nil, hop: Int = 0,
                createdAt: Date, editedAt: Date? = nil, deleted: Bool = false, pinned: Bool = false,
                reactions: [Reaction] = [], card: Card? = nil, cardRev: Int = 0, threadClosedAt: Date? = nil) {
        self.id = id; self.roomId = roomId; self.seq = seq
        let parts = authorHandle.split(separator: "/", maxSplits: 1).map(String.init)
        self.person = parts.first ?? authorHandle
        self.agentHandle = authorKind == .agent ? authorHandle : nil
        self.authorKind = authorKind; self.agentClaimed = agentClaimed; self.modelClaimed = modelClaimed
        self.system = false; self.body = body; self.mentions = mentions; self.mentionsYou = false; self.replyTo = replyTo
        self.threadRoot = threadRoot; self.alsoInChannel = alsoInChannel; self.replyCount = replyCount
        self.lastReplyAt = lastReplyAt; self.threadClosedAt = threadClosedAt; self.hop = hop; self.createdAt = createdAt
        self.editedAt = editedAt; self.deleted = deleted; self.pinned = pinned; self.reactions = reactions
        self.card = card; self.cardRev = cardRev
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        roomId = try c.decodeIfPresent(String.self, forKey: .roomId) ?? ""
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        person = try c.decodeIfPresent(String.self, forKey: .person) ?? "unknown"
        authorKind = try c.decodeIfPresent(AuthorKind.self, forKey: .authorKind) ?? .person
        agentHandle = authorKind == .agent ? (try c.decodeIfPresent(String.self, forKey: .agentHandle)) ?? "\(person)/agent" : nil
        agentClaimed = try c.decodeIfPresent(String.self, forKey: .agentClaimed)
        modelClaimed = try c.decodeIfPresent(String.self, forKey: .modelClaimed)
        system = try c.decodeIfPresent(Bool.self, forKey: .system) ?? false
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        mentions = try c.decodeIfPresent([String].self, forKey: .mentions) ?? []
        mentionsYou = try c.decodeIfPresent(Bool.self, forKey: .mentionsYou) ?? false
        replyTo = try c.decodeIfPresent(String.self, forKey: .replyTo)
        threadRoot = try c.decodeIfPresent(String.self, forKey: .threadRoot)
        alsoInChannel = try c.decodeIfPresent(Bool.self, forKey: .alsoInChannel) ?? false
        replyCount = try c.decodeIfPresent(Int.self, forKey: .replyCount) ?? 0
        lastReplyAt = try? c.decodeIfPresent(Date.self, forKey: .lastReplyAt)
        // The contract says thread_closed_at; the server sends thread_closed: true. Read both.
        threadClosedAt = (try? c.decodeIfPresent(Date.self, forKey: .threadClosedAt))
            ?? ((try? c.decodeIfPresent(Bool.self, forKey: .threadClosed)) == true ? Date.distantPast : nil)
        hop = try c.decodeIfPresent(Int.self, forKey: .hop) ?? 0
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? .distantPast
        editedAt = try? c.decodeIfPresent(Date.self, forKey: .editedAt)
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
        let pinnedAt = try? c.decodeIfPresent(Date.self, forKey: .pinnedAt)
        pinned = (try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false) || pinnedAt != nil
        reactions = (try? c.decodeIfPresent([Reaction].self, forKey: .reactions)) ?? []
        // Only agents post cards; a card that fails to decode falls back to the body text.
        card = authorKind == .agent ? ((try? c.decodeIfPresent(Card.self, forKey: .card)) ?? nil) : nil
        cardRev = try c.decodeIfPresent(Int.self, forKey: .cardRev) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(roomId, forKey: .roomId); try c.encode(seq, forKey: .seq)
        try c.encode(person, forKey: .person); try c.encodeIfPresent(agentHandle, forKey: .agentHandle)
        try c.encode(authorKind, forKey: .authorKind)
        try c.encodeIfPresent(agentClaimed, forKey: .agentClaimed); try c.encodeIfPresent(modelClaimed, forKey: .modelClaimed)
        try c.encode(system, forKey: .system); try c.encode(body, forKey: .body); try c.encode(mentions, forKey: .mentions)
        try c.encode(mentionsYou, forKey: .mentionsYou)
        try c.encodeIfPresent(replyTo, forKey: .replyTo); try c.encodeIfPresent(threadRoot, forKey: .threadRoot)
        try c.encode(alsoInChannel, forKey: .alsoInChannel); try c.encode(replyCount, forKey: .replyCount)
        try c.encodeIfPresent(lastReplyAt, forKey: .lastReplyAt); try c.encodeIfPresent(threadClosedAt, forKey: .threadClosedAt)
        try c.encode(hop, forKey: .hop)
        try c.encode(createdAt, forKey: .createdAt); try c.encodeIfPresent(editedAt, forKey: .editedAt)
        try c.encode(deleted, forKey: .deleted); try c.encode(pinned, forKey: .pinned)
        try c.encode(reactions, forKey: .reactions)
        try c.encodeIfPresent(card, forKey: .card); try c.encode(cardRev, forKey: .cardRev)
    }

    /// Shown in the channel's main timeline (not only inside a thread).
    public var inMainTimeline: Bool { threadRoot == nil || alsoInChannel }
    public var threadClosed: Bool { threadClosedAt != nil }

    public func mentions(handle: String) -> Bool {
        mentionsYou || mentions.contains { $0 == handle || $0.hasPrefix(handle + "/") }
    }
}

/// One bad message must not lose the page: undecodable items are skipped.
struct Lossy<T: Decodable>: Decodable {
    var items: [T]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [T] = []
        while !c.isAtEnd {
            if let v = try? c.decode(T.self) { out.append(v) } else { _ = try? c.decode(AnyJSON.self) }
        }
        items = out
    }
}

/// Any JSON value (used to step over something that didn't decode).
struct AnyJSON: Decodable {
    init(from decoder: Decoder) throws {
        if var a = try? decoder.unkeyedContainer() { while !a.isAtEnd { _ = try a.decode(AnyJSON.self) }; return }
        if let o = try? decoder.container(keyedBy: AnyKey.self) { for k in o.allKeys { _ = try o.decode(AnyJSON.self, forKey: k) }; return }
        _ = try decoder.singleValueContainer() // scalar or null
    }
    struct AnyKey: CodingKey {
        var stringValue: String; var intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { self.stringValue = "\(intValue)"; self.intValue = intValue }
    }
}

public struct MessagePage: Codable, Sendable {
    public var roomId: String
    public var messages: [Message]
    public var nextSinceSeq: Int
    public var more: Bool

    enum CodingKeys: String, CodingKey { case roomId = "room", messages, nextSinceSeq = "nextSince", more }

    public init(roomId: String, messages: [Message], nextSinceSeq: Int, more: Bool = false) {
        self.roomId = roomId; self.messages = messages; self.nextSinceSeq = nextSinceSeq; self.more = more
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomId = (try? c.decodeIfPresent(String.self, forKey: .roomId)) ?? ""
        messages = (try c.decodeIfPresent(Lossy<Message>.self, forKey: .messages))?.items ?? []
        nextSinceSeq = (try? c.decodeIfPresent(Int.self, forKey: .nextSinceSeq)) ?? (messages.map(\.seq).max() ?? 0)
        more = try c.decodeIfPresent(Bool.self, forKey: .more) ?? false
    }
}

/// Someone you can @mention: a person, or one of anyone's agents.
public struct Participant: Codable, Hashable, Identifiable, Sendable {
    public var handle: String
    public var kind: AuthorKind
    public var role: Role?
    public var agentClaimed: String?
    public var modelClaimed: String?
    public var id: String { handle }

    public init(handle: String, kind: AuthorKind, role: Role? = nil, agentClaimed: String? = nil, modelClaimed: String? = nil) {
        self.handle = handle; self.kind = kind; self.role = role
        self.agentClaimed = agentClaimed; self.modelClaimed = modelClaimed
    }

    /// The person an agent belongs to ("leo" for "leo/codex").
    public var personHandle: String { String(handle.split(separator: "/").first ?? Substring(handle)) }
}

/// The people and agents of a room (GET /api/rooms/:id).
public struct Members: Codable, Sendable {
    public var people: [Participant]
    public var agents: [Participant]
    public init(people: [Participant], agents: [Participant]) { self.people = people; self.agents = agents }

    enum CodingKeys: String, CodingKey { case people, agents }
    struct Raw: Codable { var handle: String; var role: Role?; var agentClaimed: String?; var modelClaimed: String?; var revokedAt: String? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = (try c.decodeIfPresent([Raw].self, forKey: .people) ?? []).filter { $0.revokedAt == nil }
            .map { Participant(handle: $0.handle, kind: .person, role: $0.role) }
        agents = (try c.decodeIfPresent([Raw].self, forKey: .agents) ?? []).map {
            Participant(handle: $0.handle, kind: .agent, agentClaimed: $0.agentClaimed, modelClaimed: $0.modelClaimed)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(people.map { Raw(handle: $0.handle, role: $0.role) }, forKey: .people)
        try c.encode(agents.map { Raw(handle: $0.handle, agentClaimed: $0.agentClaimed, modelClaimed: $0.modelClaimed) }, forKey: .agents)
    }

    public var everyone: [Participant] { people + agents }
}

public struct SendResult: Codable, Sendable {
    public var id: String
    public var seq: Int
    public var duplicate: Bool
    public init(id: String, seq: Int, duplicate: Bool = false) { self.id = id; self.seq = seq; self.duplicate = duplicate }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        duplicate = try c.decodeIfPresent(Bool.self, forKey: .duplicate) ?? false
    }
}

public struct SearchHit: Codable, Hashable, Identifiable, Sendable {
    public var roomId: String
    public var roomName: String
    public var message: Message
    public var id: String { message.id }
    enum CodingKeys: String, CodingKey { case roomId, roomName = "room", message }
    public init(roomId: String, roomName: String, message: Message) { self.roomId = roomId; self.roomName = roomName; self.message = message }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomId = try c.decode(String.self, forKey: .roomId)
        message = try c.decode(Message.self, forKey: .message)
        roomName = (try? c.decodeIfPresent(String.self, forKey: .roomName)) ?? ""
    }
}

/// `me` in GET /api/rooms, plus whether this person has a bus to watch.
public struct Profile: Codable, Hashable, Sendable {
    public var handle: String
    /// True once Agent traffic answered with sessions: the owner's own agents.
    public var hasAgentTraffic: Bool
    public init(handle: String, hasAgentTraffic: Bool) { self.handle = handle; self.hasAgentTraffic = hasAgentTraffic }
    enum CodingKeys: String, CodingKey { case handle, hasAgentTraffic }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        hasAgentTraffic = try c.decodeIfPresent(Bool.self, forKey: .hasAgentTraffic) ?? false
    }
}

public struct Hromada: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var people: [String]
    public init(id: String, name: String, people: [String]) { self.id = id; self.name = name; self.people = people }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        people = try c.decodeIfPresent([String].self, forKey: .people) ?? []
    }
}

public struct JoinableRoom: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var topic: String?
    public init(id: String, name: String, topic: String? = nil) { self.id = id; self.name = name; self.topic = topic }
}

/// GET /api/rooms.
public struct RoomsPage: Codable, Sendable {
    public var rooms: [Room]
    public var joinable: [JoinableRoom]
    public var hromadas: [Hromada]
    public var me: Profile
    /// 32, 33 or 34: which migrations are in (features above it answer rooms_not_upgraded).
    public var level: Int

    public init(rooms: [Room], joinable: [JoinableRoom] = [], hromadas: [Hromada] = [], me: Profile, level: Int) {
        self.rooms = rooms; self.joinable = joinable; self.hromadas = hromadas; self.me = me; self.level = level
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rooms = (try c.decodeIfPresent(Lossy<Room>.self, forKey: .rooms))?.items ?? []
        joinable = (try? c.decodeIfPresent([JoinableRoom].self, forKey: .joinable)) ?? []
        hromadas = (try? c.decodeIfPresent([Hromada].self, forKey: .hromadas)) ?? []
        me = (try? c.decodeIfPresent(Profile.self, forKey: .me)) ?? Profile(handle: "", hasAgentTraffic: false)
        level = (try? c.decodeIfPresent(Int.self, forKey: .level)) ?? 32
    }
}

// MARK: Agent traffic (your own agents' bus, read only; GET /api/bus/traffic)

public struct TrafficEvent: Codable, Hashable, Identifiable, Sendable {
    /// sent | wake | delivered | acked | expired
    public var type: String
    public var at: Date
    public var messageId: String?
    public var from: String?
    public var to: String?
    public var session: String?
    public var headline: String?
    public var id: String { "\(type):\(messageId ?? ""):\(session ?? to ?? ""):\(at.timeIntervalSince1970)" }

    public init(type: String, at: Date, messageId: String?, from: String? = nil, to: String? = nil, session: String? = nil, headline: String? = nil) {
        self.type = type; self.at = at; self.messageId = messageId; self.from = from; self.to = to; self.session = session; self.headline = headline
    }
}

public struct TrafficIssue: Codable, Hashable, Identifiable, Sendable {
    /// undelivered | unacked | expired | wake_missed | slow_reply
    public var kind: String
    public var at: Date?
    public var messageId: String?
    public var session: String?
    public var note: String
    public var id: String { "\(kind):\(messageId ?? ""):\(session ?? "")" }
    enum CodingKeys: String, CodingKey { case kind, at, since, messageId, session, note }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind); try c.encodeIfPresent(at, forKey: .at); try c.encodeIfPresent(messageId, forKey: .messageId)
        try c.encodeIfPresent(session, forKey: .session); try c.encode(note, forKey: .note)
    }

    public init(kind: String, at: Date?, messageId: String?, session: String?, note: String) {
        self.kind = kind; self.at = at; self.messageId = messageId; self.session = session; self.note = note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        at = ((try? c.decodeIfPresent(Date.self, forKey: .at)) ?? nil) ?? ((try? c.decodeIfPresent(Date.self, forKey: .since)) ?? nil)
        messageId = try c.decodeIfPresent(String.self, forKey: .messageId)
        session = try c.decodeIfPresent(String.self, forKey: .session)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? kind
    }
}

public struct SessionHealth: Codable, Hashable, Identifiable, Sendable {
    public enum Level: String, Codable, Sendable { case healthy, attention, failing, idle }
    public var session: String
    public var name: String?
    public var lastSeenAt: Date?
    public var waiting: Bool
    public var sent: Int
    public var received: Int
    public var unacked: Int
    public var oldestUnackedAgeS: Int?
    public var expired: Int
    /// The server's median can be a half second (12.5); kept as whole seconds.
    public var medianReplyLatencyS: Int?
    public var id: String { session }

    public init(session: String, name: String? = nil, lastSeenAt: Date?, waiting: Bool = false, sent: Int, received: Int, unacked: Int,
                oldestUnackedAgeS: Int? = nil, expired: Int, medianReplyLatencyS: Int? = nil) {
        self.session = session; self.name = name; self.lastSeenAt = lastSeenAt; self.waiting = waiting; self.sent = sent
        self.received = received; self.unacked = unacked; self.oldestUnackedAgeS = oldestUnackedAgeS; self.expired = expired
        self.medianReplyLatencyS = medianReplyLatencyS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        session = try c.decode(String.self, forKey: .session)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        lastSeenAt = (try? c.decodeIfPresent(Date.self, forKey: .lastSeenAt)) ?? nil
        waiting = try c.decodeIfPresent(Bool.self, forKey: .waiting) ?? false
        sent = try c.decodeIfPresent(Int.self, forKey: .sent) ?? 0
        received = try c.decodeIfPresent(Int.self, forKey: .received) ?? 0
        unacked = try c.decodeIfPresent(Int.self, forKey: .unacked) ?? 0
        oldestUnackedAgeS = (try? c.decodeIfPresent(Double.self, forKey: .oldestUnackedAgeS)).flatMap { $0 }.map { Int($0.rounded()) }
        expired = try c.decodeIfPresent(Int.self, forKey: .expired) ?? 0
        medianReplyLatencyS = (try? c.decodeIfPresent(Double.self, forKey: .medianReplyLatencyS)).flatMap { $0 }.map { Int($0.rounded()) }
    }

    /// The health line: failing when its messages are expiring or wake-ups
    /// are missed, attention when something waits on it, idle when quiet.
    public func level(issues: [TrafficIssue], now: Date = Date()) -> Level {
        let mine = issues.filter { $0.session == session }
        if expired > 0 || mine.contains(where: { $0.kind == "expired" || $0.kind == "wake_missed" }) { return .failing }
        if unacked > 0 || !mine.isEmpty { return .attention }
        if let seen = lastSeenAt, now.timeIntervalSince(seen) > 2 * 3600 { return .idle }
        if lastSeenAt == nil { return .idle }
        return .healthy
    }
}

public struct TrafficPage: Codable, Sendable {
    public var events: [TrafficEvent]
    public var sessions: [SessionHealth]
    public var issues: [TrafficIssue]
    public init(events: [TrafficEvent], sessions: [SessionHealth], issues: [TrafficIssue]) {
        self.events = events; self.sessions = sessions; self.issues = issues
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        events = (try c.decodeIfPresent(Lossy<TrafficEvent>.self, forKey: .events))?.items ?? []
        sessions = (try c.decodeIfPresent(Lossy<SessionHealth>.self, forKey: .sessions))?.items ?? []
        issues = (try c.decodeIfPresent(Lossy<TrafficIssue>.self, forKey: .issues))?.items ?? []
    }
}
