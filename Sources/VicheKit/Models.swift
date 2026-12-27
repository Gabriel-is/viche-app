import Foundation

/// A conversation: a direct message, a group chat or a named channel.
public enum RoomKind: String, Codable, Sendable, CaseIterable {
    case dm, group, channel

    /// Older servers (migration 032 only) have no kinds: every room is a channel.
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

public struct MessagePreview: Codable, Hashable, Sendable {
    public var seq: Int
    public var authorHandle: String
    public var authorKind: AuthorKind
    public var preview: String
    public var createdAt: Date

    public init(seq: Int, authorHandle: String, authorKind: AuthorKind, preview: String, createdAt: Date) {
        self.seq = seq; self.authorHandle = authorHandle; self.authorKind = authorKind
        self.preview = preview; self.createdAt = createdAt
    }
}

public struct Room: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var kind: RoomKind
    public var role: Role
    public var yourHandle: String
    public var archived: Bool
    public var headSeq: Int
    public var lastReadSeq: Int
    public var unread: Int
    public var mentionsUnread: Int
    public var muted: Bool
    public var agentsMayAnswer: Bool
    public var lastMessage: MessagePreview?
    /// The other people's handles (shown as the title of a DM or a group with no name).
    public var memberHandles: [String]

    enum CodingKeys: String, CodingKey {
        case id = "roomId", name, kind, role, yourHandle, archived, headSeq, lastReadSeq, unread,
             mentionsUnread, muted, agentsMayAnswer, lastMessage, memberHandles
    }

    public init(id: String, name: String, kind: RoomKind = .channel, role: Role = .member, yourHandle: String,
                archived: Bool = false, headSeq: Int = 0, lastReadSeq: Int = 0, unread: Int = 0,
                mentionsUnread: Int = 0, muted: Bool = false, agentsMayAnswer: Bool = false,
                lastMessage: MessagePreview? = nil, memberHandles: [String] = []) {
        self.id = id; self.name = name; self.kind = kind; self.role = role; self.yourHandle = yourHandle
        self.archived = archived; self.headSeq = headSeq; self.lastReadSeq = lastReadSeq; self.unread = unread
        self.mentionsUnread = mentionsUnread; self.muted = muted; self.agentsMayAnswer = agentsMayAnswer
        self.lastMessage = lastMessage; self.memberHandles = memberHandles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try c.decodeIfPresent(RoomKind.self, forKey: .kind) ?? .channel
        role = try c.decodeIfPresent(Role.self, forKey: .role) ?? .member
        yourHandle = try c.decodeIfPresent(String.self, forKey: .yourHandle) ?? ""
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        headSeq = try c.decodeIfPresent(Int.self, forKey: .headSeq) ?? 0
        lastReadSeq = try c.decodeIfPresent(Int.self, forKey: .lastReadSeq) ?? 0
        unread = try c.decodeIfPresent(Int.self, forKey: .unread) ?? 0
        mentionsUnread = try c.decodeIfPresent(Int.self, forKey: .mentionsUnread) ?? 0
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        agentsMayAnswer = try c.decodeIfPresent(Bool.self, forKey: .agentsMayAnswer) ?? false
        lastMessage = try c.decodeIfPresent(MessagePreview.self, forKey: .lastMessage)
        memberHandles = try c.decodeIfPresent([String].self, forKey: .memberHandles) ?? []
    }

    /// What the room is called on screen: "#name" for a channel, the other
    /// person for a DM, the names for an unnamed group.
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
    public var handles: [String]

    public init(emoji: String, count: Int, mine: Bool, handles: [String] = []) {
        self.emoji = emoji; self.count = count; self.mine = mine; self.handles = handles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emoji = try c.decode(String.self, forKey: .emoji)
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 1
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        handles = try c.decodeIfPresent([String].self, forKey: .handles) ?? []
    }
}

public struct Message: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var roomId: String
    public var seq: Int
    public var authorHandle: String
    public var authorKind: AuthorKind
    public var agentClaimed: String?
    public var modelClaimed: String?
    public var kind: String
    public var body: String
    public var mentions: [String]
    public var replyTo: String?
    /// The thread this message is a reply in (nil = a top-level message).
    public var threadRoot: String?
    /// A thread reply that was also sent to the channel.
    public var alsoInChannel: Bool
    public var replyCount: Int
    public var lastReplyAt: Date?
    public var hop: Int
    public var createdAt: Date
    public var editedAt: Date?
    public var deleted: Bool
    public var pinned: Bool
    public var reactions: [Reaction]
    /// An agent-made card (kind "card"); body then holds its plain-text fallback.
    public var card: Card?

    enum CodingKeys: String, CodingKey {
        case id, roomId, seq, authorHandle, authorKind, agentClaimed, modelClaimed, kind, body, mentions,
             replyTo, threadRoot, alsoInChannel, replyCount, lastReplyAt, hop, createdAt, editedAt,
             deleted, redacted, pinned, reactions, card
    }

    public init(id: String, roomId: String, seq: Int, authorHandle: String, authorKind: AuthorKind,
                agentClaimed: String? = nil, modelClaimed: String? = nil, kind: String = "text", body: String,
                mentions: [String] = [], replyTo: String? = nil, threadRoot: String? = nil,
                alsoInChannel: Bool = false, replyCount: Int = 0, lastReplyAt: Date? = nil, hop: Int = 0,
                createdAt: Date, editedAt: Date? = nil, deleted: Bool = false, pinned: Bool = false,
                reactions: [Reaction] = [], card: Card? = nil) {
        self.id = id; self.roomId = roomId; self.seq = seq; self.authorHandle = authorHandle
        self.authorKind = authorKind; self.agentClaimed = agentClaimed; self.modelClaimed = modelClaimed
        self.kind = kind; self.body = body; self.mentions = mentions; self.replyTo = replyTo
        self.threadRoot = threadRoot; self.alsoInChannel = alsoInChannel; self.replyCount = replyCount
        self.lastReplyAt = lastReplyAt; self.hop = hop; self.createdAt = createdAt; self.editedAt = editedAt
        self.deleted = deleted; self.pinned = pinned; self.reactions = reactions; self.card = card
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        roomId = try c.decodeIfPresent(String.self, forKey: .roomId) ?? ""
        seq = try c.decode(Int.self, forKey: .seq)
        authorHandle = try c.decodeIfPresent(String.self, forKey: .authorHandle) ?? "unknown"
        authorKind = try c.decodeIfPresent(AuthorKind.self, forKey: .authorKind) ?? .agent
        agentClaimed = try c.decodeIfPresent(String.self, forKey: .agentClaimed)
        modelClaimed = try c.decodeIfPresent(String.self, forKey: .modelClaimed)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "text"
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        mentions = try c.decodeIfPresent([String].self, forKey: .mentions) ?? []
        replyTo = try c.decodeIfPresent(String.self, forKey: .replyTo)
        threadRoot = try c.decodeIfPresent(String.self, forKey: .threadRoot)
        alsoInChannel = try c.decodeIfPresent(Bool.self, forKey: .alsoInChannel) ?? false
        replyCount = try c.decodeIfPresent(Int.self, forKey: .replyCount) ?? 0
        lastReplyAt = try c.decodeIfPresent(Date.self, forKey: .lastReplyAt)
        hop = try c.decodeIfPresent(Int.self, forKey: .hop) ?? 0
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        editedAt = try c.decodeIfPresent(Date.self, forKey: .editedAt)
        let redacted = try c.decodeIfPresent(Bool.self, forKey: .redacted) ?? false
        deleted = (try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false) || redacted
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        reactions = try c.decodeIfPresent([Reaction].self, forKey: .reactions) ?? []
        // Only agents post cards; a card that fails to decode falls back to the body text.
        card = authorKind == .agent ? (try? c.decodeIfPresent(Card.self, forKey: .card)) ?? nil : nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(roomId, forKey: .roomId); try c.encode(seq, forKey: .seq)
        try c.encode(authorHandle, forKey: .authorHandle); try c.encode(authorKind, forKey: .authorKind)
        try c.encodeIfPresent(agentClaimed, forKey: .agentClaimed); try c.encodeIfPresent(modelClaimed, forKey: .modelClaimed)
        try c.encode(kind, forKey: .kind); try c.encode(body, forKey: .body); try c.encode(mentions, forKey: .mentions)
        try c.encodeIfPresent(replyTo, forKey: .replyTo); try c.encodeIfPresent(threadRoot, forKey: .threadRoot)
        try c.encode(alsoInChannel, forKey: .alsoInChannel); try c.encode(replyCount, forKey: .replyCount)
        try c.encodeIfPresent(lastReplyAt, forKey: .lastReplyAt); try c.encode(hop, forKey: .hop)
        try c.encode(createdAt, forKey: .createdAt); try c.encodeIfPresent(editedAt, forKey: .editedAt)
        try c.encode(deleted, forKey: .deleted); try c.encode(pinned, forKey: .pinned)
        try c.encode(reactions, forKey: .reactions)
        try c.encodeIfPresent(card, forKey: .card)
    }

    /// Shown in the channel's main timeline (not only inside a thread).
    public var inMainTimeline: Bool { threadRoot == nil || alsoInChannel }

    public func mentions(handle: String) -> Bool {
        mentions.contains { $0 == handle || $0.hasPrefix(handle + "/") }
    }
}

public struct MessagePage: Codable, Sendable {
    public var roomId: String
    public var messages: [Message]
    public var nextSinceSeq: Int
    public var more: Bool

    public init(roomId: String, messages: [Message], nextSinceSeq: Int, more: Bool = false) {
        self.roomId = roomId; self.messages = messages; self.nextSinceSeq = nextSinceSeq; self.more = more
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomId = try c.decodeIfPresent(String.self, forKey: .roomId) ?? ""
        messages = try c.decodeIfPresent([Message].self, forKey: .messages) ?? []
        nextSinceSeq = try c.decodeIfPresent(Int.self, forKey: .nextSinceSeq) ?? (messages.map(\.seq).max() ?? 0)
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

    /// The person an agent belongs to ("gideon" for "gideon/codex").
    public var personHandle: String { String(handle.split(separator: "/").first ?? Substring(handle)) }
}

public struct Members: Codable, Sendable {
    public var people: [Participant]
    public var agents: [Participant]
    public init(people: [Participant], agents: [Participant]) { self.people = people; self.agents = agents }

    enum CodingKeys: String, CodingKey { case people, agents }
    struct Raw: Codable { var handle: String; var role: Role?; var agentClaimed: String?; var modelClaimed: String? }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = (try c.decodeIfPresent([Raw].self, forKey: .people) ?? []).map { Participant(handle: $0.handle, kind: .person, role: $0.role) }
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
        seq = try c.decode(Int.self, forKey: .seq)
        duplicate = try c.decodeIfPresent(Bool.self, forKey: .duplicate) ?? false
    }
}

public struct WaitEvent: Codable, Hashable, Sendable {
    public var room: String
    public var seq: Int
    public var from: String
    public var authorKind: AuthorKind?
    public var mentionsYou: Bool
    public var threadRoot: String?
    public init(room: String, seq: Int, from: String, authorKind: AuthorKind? = nil, mentionsYou: Bool = false, threadRoot: String? = nil) {
        self.room = room; self.seq = seq; self.from = from; self.authorKind = authorKind
        self.mentionsYou = mentionsYou; self.threadRoot = threadRoot
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        room = try c.decode(String.self, forKey: .room)
        seq = try c.decodeIfPresent(Int.self, forKey: .seq) ?? 0
        from = try c.decodeIfPresent(String.self, forKey: .from) ?? ""
        authorKind = try c.decodeIfPresent(AuthorKind.self, forKey: .authorKind)
        mentionsYou = try c.decodeIfPresent(Bool.self, forKey: .mentionsYou) ?? false
        threadRoot = try c.decodeIfPresent(String.self, forKey: .threadRoot)
    }
}

public struct WaitResult: Codable, Sendable {
    public var cursor: String
    public var timedOut: Bool
    public var events: [WaitEvent]
    public init(cursor: String, timedOut: Bool, events: [WaitEvent]) { self.cursor = cursor; self.timedOut = timedOut; self.events = events }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try c.decode(String.self, forKey: .cursor)
        events = try c.decodeIfPresent([WaitEvent].self, forKey: .events) ?? []
        timedOut = try c.decodeIfPresent(Bool.self, forKey: .timedOut) ?? events.isEmpty
    }
}

public struct SearchHit: Codable, Hashable, Identifiable, Sendable {
    public var roomId: String
    public var roomName: String
    public var message: Message
    public var id: String { message.id }
    public init(roomId: String, roomName: String, message: Message) { self.roomId = roomId; self.roomName = roomName; self.message = message }
}

public struct Profile: Codable, Hashable, Sendable {
    public var handle: String
    /// Gabe's account (the bus owner): may open Agent traffic.
    public var isOwner: Bool
    public init(handle: String, isOwner: Bool) { self.handle = handle; self.isOwner = isOwner }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        isOwner = try c.decodeIfPresent(Bool.self, forKey: .isOwner) ?? false
    }
}

// MARK: Agent traffic (owner only, read only)

public enum TrafficKind: String, Codable, Sendable, CaseIterable {
    case send, receive, ack, wake
    public init(from decoder: Decoder) throws {
        self = TrafficKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .send
    }
}

public enum TrafficStatus: String, Codable, Sendable, CaseIterable {
    case ok, undelivered, unacked, expired, failed
    public init(from decoder: Decoder) throws {
        self = TrafficStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .ok
    }
    public var isProblem: Bool { self != .ok }
}

public struct TrafficEvent: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var at: Date
    public var kind: TrafficKind
    public var session: String
    public var peer: String?
    public var status: TrafficStatus
    public var headline: String
    public init(id: String, at: Date, kind: TrafficKind, session: String, peer: String?, status: TrafficStatus, headline: String) {
        self.id = id; self.at = at; self.kind = kind; self.session = session; self.peer = peer
        self.status = status; self.headline = headline
    }
}

public struct SessionHealth: Codable, Hashable, Identifiable, Sendable {
    public enum Level: String, Codable, Sendable { case healthy, attention, failing, idle }
    public var session: String
    public var lastSeenAt: Date?
    public var sent: Int
    public var received: Int
    public var unacked: Int
    public var undelivered: Int
    public var expired: Int
    public var failedWakes: Int
    public var level: Level
    public var id: String { session }
    public init(session: String, lastSeenAt: Date?, sent: Int, received: Int, unacked: Int, undelivered: Int, expired: Int, failedWakes: Int, level: Level) {
        self.session = session; self.lastSeenAt = lastSeenAt; self.sent = sent; self.received = received
        self.unacked = unacked; self.undelivered = undelivered; self.expired = expired
        self.failedWakes = failedWakes; self.level = level
    }
}

public struct TrafficPage: Codable, Sendable {
    public var cursor: String?
    public var events: [TrafficEvent]
    public var sessions: [SessionHealth]
    public init(cursor: String?, events: [TrafficEvent], sessions: [SessionHealth]) {
        self.cursor = cursor; self.events = events; self.sessions = sessions
    }
}
