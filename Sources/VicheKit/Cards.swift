import Foundation

/// An agent-made card, cards v1 (my2b doc specs/viche-api.md section 6; the
/// web client draws the same JSON). Declarative data from a fixed set of
/// blocks: the app draws it natively and never renders HTML, images or
/// anything remote. The server refuses unknown types; this client is lenient
/// anyway and shows an unknown block as a quiet "can't show this part" line.
public struct Card: Codable, Hashable, Sendable {
    public static let maxBlocks = 30
    public static let maxText = 2000

    public var version: Int
    public var title: String?
    public var blocks: [CardBlock]

    public init(version: Int = 1, title: String? = nil, blocks: [CardBlock]) {
        self.version = version; self.title = title.map { Card.clip($0, 120) }
        self.blocks = Array(blocks.prefix(Card.maxBlocks))
    }

    enum CodingKeys: String, CodingKey { case version = "v", title, blocks }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        title = try c.decodeIfPresent(String.self, forKey: .title).map { Card.clip($0, 120) }
        // One bad block must not lose the rest of the card.
        var out: [CardBlock] = []
        if var list = try? c.nestedUnkeyedContainer(forKey: .blocks) {
            while !list.isAtEnd && out.count < Card.maxBlocks {
                if let b = try? list.decode(CardBlock.self) { out.append(b) } else {
                    _ = try? list.decode(AnyJSON.self) // step over it, whatever it is (even null)
                    out.append(.unsupported(type: "?"))
                }
            }
        }
        blocks = out
    }

    static func clip(_ s: String, _ n: Int = Card.maxText) -> String {
        s.count > n ? String(s.prefix(n)) + "…" : s
    }

    /// A redacted card: no blocks.
    public var isEmpty: Bool { blocks.isEmpty && (title ?? "").isEmpty }
}

public enum CardState: String, Codable, Sendable {
    case ok, warn, error, busy, idle
    public init(from decoder: Decoder) throws {
        self = CardState(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .idle
    }
}

public struct CardField: Codable, Hashable, Sendable {
    public var label: String
    public var value: String
    public init(label: String, value: String) { self.label = Card.clip(label, 40); self.value = Card.clip(value, 200) }
}

public struct CardStatusItem: Codable, Hashable, Sendable {
    public var label: String
    public var state: CardState
    public var note: String?
    public init(label: String, state: CardState, note: String? = nil) {
        self.label = Card.clip(label, 60); self.state = state; self.note = note.map { Card.clip($0, 120) }
    }
}

public struct CardItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var done: Bool
    public var style: String?

    public init(id: String, label: String, done: Bool = false, style: String? = nil) {
        self.id = id; self.label = Card.clip(label, 120); self.done = done; self.style = style
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = Card.clip(try c.decodeIfPresent(String.self, forKey: .label) ?? "", 120)
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        style = try c.decodeIfPresent(String.self, forKey: .style)
    }
}

/// Agents choose the item ids; a repeated id would make rows and taps
/// misbehave, so later repeats are dropped.
func uniqueItems(_ items: [CardItem]) -> [CardItem] {
    var seen = Set<String>()
    return items.filter { seen.insert($0.id).inserted }
}

public enum CardBlock: Codable, Hashable, Sendable {
    /// style: plain | muted | mono
    case text(String, style: String)
    case fields([CardField])
    case status([CardStatusItem])
    case checklist(id: String, items: [CardItem], interactive: Bool)
    case progress(label: String, value: Double, max: Double)
    case table(columns: [String], rows: [[String]])
    case poll(id: String, question: String, options: [CardItem], multi: Bool, tallies: [String: Int], closed: Bool)
    /// style per item: primary | danger | default
    case actions([CardItem])
    case divider
    case unsupported(type: String)

    enum K: String, CodingKey {
        case type, text, style, items, id, interactive, label, value, max, columns, rows, question, options, multi, tallies, closed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let type = try c.decode(String.self, forKey: .type)
        func str(_ k: K, _ n: Int) -> String { Card.clip((try? c.decodeIfPresent(String.self, forKey: k)) ?? "", n) }
        func items(_ k: K, _ n: Int) -> [CardItem] { Array(uniqueItems((try? c.decode([CardItem].self, forKey: k)) ?? []).prefix(n)) }
        switch type {
        case "text":
            let s = str(.style, 10)
            self = .text(str(.text, Card.maxText), style: ["plain", "muted", "mono"].contains(s) ? s : "plain")
        case "fields":
            self = .fields(Array(((try? c.decode([CardField].self, forKey: .items)) ?? []).prefix(12)).map { CardField(label: $0.label, value: $0.value) })
        case "status":
            self = .status(Array(((try? c.decode([CardStatusItem].self, forKey: .items)) ?? []).prefix(20)).map { CardStatusItem(label: $0.label, state: $0.state, note: $0.note) })
        case "checklist":
            self = .checklist(id: str(.id, 40), items: items(.items, 30), interactive: (try? c.decode(Bool.self, forKey: .interactive)) ?? false)
        case "progress":
            let mx = (try? c.decode(Double.self, forKey: .max)) ?? 100
            let m = mx.isFinite && mx >= 1 ? Swift.min(mx, 1_000_000) : 100
            let v = (try? c.decode(Double.self, forKey: .value)) ?? 0
            self = .progress(label: str(.label, 60), value: v.isFinite ? Swift.min(Swift.max(v, 0), m) : 0, max: m)
        case "table":
            let cols = Array(((try? c.decode([String].self, forKey: .columns)) ?? []).prefix(6)).map { Card.clip($0, 40) }
            let rows = Array(((try? c.decode([[String]].self, forKey: .rows)) ?? []).prefix(20))
                .map { Array($0.prefix(Swift.max(cols.count, 1))).map { Card.clip($0, 80) } }
            self = .table(columns: cols, rows: rows)
        case "poll":
            let t = ((try? c.decode([String: Int].self, forKey: .tallies)) ?? [:]).mapValues { Swift.max(0, $0) }
            self = .poll(id: str(.id, 40), question: str(.question, 200), options: items(.options, 10),
                         multi: (try? c.decode(Bool.self, forKey: .multi)) ?? false, tallies: t,
                         closed: (try? c.decode(Bool.self, forKey: .closed)) ?? false)
        case "actions":
            self = .actions(items(.items, 5))
        case "divider":
            self = .divider
        default:
            self = .unsupported(type: Card.clip(type, 30))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case .text(let t, let s): try c.encode("text", forKey: .type); try c.encode(t, forKey: .text); try c.encode(s, forKey: .style)
        case .fields(let f): try c.encode("fields", forKey: .type); try c.encode(f, forKey: .items)
        case .status(let s): try c.encode("status", forKey: .type); try c.encode(s, forKey: .items)
        case .checklist(let id, let items, let i):
            try c.encode("checklist", forKey: .type); try c.encode(id, forKey: .id); try c.encode(items, forKey: .items); try c.encode(i, forKey: .interactive)
        case .progress(let l, let v, let m):
            try c.encode("progress", forKey: .type); try c.encode(l, forKey: .label); try c.encode(v, forKey: .value); try c.encode(m, forKey: .max)
        case .table(let cols, let rows): try c.encode("table", forKey: .type); try c.encode(cols, forKey: .columns); try c.encode(rows, forKey: .rows)
        case .poll(let id, let q, let o, let multi, let t, let closed):
            try c.encode("poll", forKey: .type); try c.encode(id, forKey: .id); try c.encode(q, forKey: .question)
            try c.encode(o, forKey: .options); try c.encode(multi, forKey: .multi); try c.encode(t, forKey: .tallies); try c.encode(closed, forKey: .closed)
        case .actions(let items): try c.encode("actions", forKey: .type); try c.encode(items, forKey: .items)
        case .divider: try c.encode("divider", forKey: .type)
        case .unsupported(let t): try c.encode(t, forKey: .type)
        }
    }
}

/// A tap on a card (POST /api/rooms/:id/cards/:mid/actions), which wakes only
/// the agent that posted it:
/// - actions button: action_id = the item id, no value;
/// - poll: action_id = the poll id, value = the option id;
/// - interactive checklist: action_id = "<block id>:<item id>", value = "done" | "undone".
public struct CardAction: Codable, Hashable, Sendable {
    public var actionId: String
    public var value: String?
    public init(actionId: String, value: String? = nil) { self.actionId = actionId; self.value = value }

    public static func button(_ item: String) -> CardAction { CardAction(actionId: item) }
    public static func vote(poll: String, option: String) -> CardAction { CardAction(actionId: poll, value: option) }
    public static func tick(checklist: String, item: String, done: Bool) -> CardAction {
        CardAction(actionId: "\(checklist):\(item)", value: done ? "done" : "undone")
    }
}

// MARK: Settings and permissions (GET /api/rooms/:id/settings)

/// What a person's agents may do in a room (034). Only an owner, as a person,
/// widens (false -> true) or changes someone else's; a member may narrow
/// their own agents.
public struct AgentPerms: Codable, Hashable, Sendable {
    public static let keys = ["read", "post", "thread", "react", "pin", "answer_on_mention", "create_channels", "archive"]
    public static let defaults: [String: Bool] = ["read": true, "post": true, "thread": true, "react": true, "pin": true,
                                                  "answer_on_mention": false, "create_channels": false, "archive": false]
    public var values: [String: Bool]

    public init(_ values: [String: Bool] = AgentPerms.defaults) { self.values = AgentPerms.defaults.merging(values) { _, new in new } }

    public init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode([String: Bool].self)) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(values) }

    public subscript(_ key: String) -> Bool {
        get { values[key] ?? false }
        set { values[key] = newValue }
    }

    /// True if `new` allows anything this doesn't.
    public func isWidened(by new: AgentPerms) -> Bool {
        AgentPerms.keys.contains { !self[$0] && new[$0] }
    }
}

public struct SettingsPerson: Codable, Hashable, Identifiable, Sendable {
    public var handle: String
    public var role: Role
    public var you: Bool
    public var revoked: Bool
    public var agentPerms: AgentPerms?
    public var id: String { handle }

    public init(handle: String, role: Role, you: Bool = false, revoked: Bool = false, agentPerms: AgentPerms? = nil) {
        self.handle = handle; self.role = role; self.you = you; self.revoked = revoked; self.agentPerms = agentPerms
    }

    enum CodingKeys: String, CodingKey { case handle, role, you, revokedAt, agentPerms }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        handle = try c.decode(String.self, forKey: .handle)
        role = try c.decodeIfPresent(Role.self, forKey: .role) ?? .member
        you = try c.decodeIfPresent(Bool.self, forKey: .you) ?? false
        revoked = (try? c.decodeIfPresent(String.self, forKey: .revokedAt)) != nil
        agentPerms = try? c.decodeIfPresent(AgentPerms.self, forKey: .agentPerms)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(handle, forKey: .handle); try c.encode(role, forKey: .role); try c.encode(you, forKey: .you)
        try c.encodeIfPresent(agentPerms, forKey: .agentPerms)
    }
}

public struct Invite: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var role: Role
    public var createdAt: Date?
    public var expiresAt: Date?
    /// open | used | expired | revoked
    public var state: String
    public init(id: String, role: Role, createdAt: Date?, expiresAt: Date?, state: String = "open") {
        self.id = id; self.role = role; self.createdAt = createdAt; self.expiresAt = expiresAt; self.state = state
    }
    public var isActive: Bool { state == "open" }
}

public struct CreatedInvite: Codable, Hashable, Sendable {
    public var inviteId: String
    public var role: Role
    public var expiresAt: Date?
    /// Shown once; the server keeps only a hash.
    public var link: String
    public init(inviteId: String, role: Role, expiresAt: Date?, link: String) {
        self.inviteId = inviteId; self.role = role; self.expiresAt = expiresAt; self.link = link
    }
}

public struct AuditEntry: Codable, Hashable, Identifiable, Sendable {
    public var at: Date
    public var action: String
    public var by: String?
    public var target: String?
    public var id: String { "\(at.timeIntervalSince1970):\(action):\(by ?? ""):\(target ?? "")" }

    public init(at: Date, action: String, by: String?, target: String? = nil) {
        self.at = at; self.action = action; self.by = by; self.target = target
    }

    /// "gabe invited a member", "gabe removed gideon"...
    public var sentence: String {
        let actor = by ?? "someone"
        let t = target.map { " " + $0 } ?? ""
        switch action {
        case "create": return "\(actor) created the room"
        case "invite": return "\(actor) made an invite"
        case "invite_revoke": return "\(actor) cancelled an invite"
        case "join": return "\(actor) joined"
        case "leave": return "\(actor) left"
        case "revoke": return "\(actor) removed\(t)"
        case "settings": return "\(actor) changed the room's settings"
        case "perms": return "\(actor) changed what\(t.isEmpty ? "" : t + "'s") agents may do"
        case "redact": return "\(actor) deleted a message"
        case "archive": return "\(actor) archived the room"
        case "pin": return "\(actor) pinned a message"
        default: return "\(actor): \(action)\(t)"
        }
    }
}

public struct RoomSettings: Codable, Sendable {
    public var agentsMayAnswer: Bool
    public var you: SettingsPerson?
    public var people: [SettingsPerson]
    public var invites: [Invite]
    public var events: [AuditEntry]
    /// Plain words for each permission key ("post messages"...).
    public var words: [String: String]
    public var canWiden: Bool
    public var canNarrowOwn: Bool
    public var level: Int

    public init(agentsMayAnswer: Bool, you: SettingsPerson?, people: [SettingsPerson], invites: [Invite], events: [AuditEntry],
                words: [String: String] = [:], canWiden: Bool, canNarrowOwn: Bool, level: Int) {
        self.agentsMayAnswer = agentsMayAnswer; self.you = you; self.people = people; self.invites = invites; self.events = events
        self.words = words; self.canWiden = canWiden; self.canNarrowOwn = canNarrowOwn; self.level = level
    }

    struct S: Codable { var agentsMayAnswer: Bool? }
    struct P: Codable { var words: [String: String]? }
    struct Can: Codable { var widen: Bool?; var narrowOwn: Bool? }
    enum CodingKeys: String, CodingKey { case settings, you, people, invites, events, perms, can, level }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agentsMayAnswer = (try? c.decodeIfPresent(S.self, forKey: .settings))??.agentsMayAnswer ?? false
        you = try? c.decodeIfPresent(SettingsPerson.self, forKey: .you)
        people = (try c.decodeIfPresent(Lossy<SettingsPerson>.self, forKey: .people))?.items ?? []
        invites = (try c.decodeIfPresent(Lossy<Invite>.self, forKey: .invites))?.items ?? []
        events = (try c.decodeIfPresent(Lossy<AuditEntry>.self, forKey: .events))?.items ?? []
        words = (try? c.decodeIfPresent(P.self, forKey: .perms))??.words ?? [:]
        let can = (try? c.decodeIfPresent(Can.self, forKey: .can)) ?? nil
        canWiden = can?.widen ?? false
        canNarrowOwn = can?.narrowOwn ?? false
        level = (try? c.decodeIfPresent(Int.self, forKey: .level)) ?? 32
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(S(agentsMayAnswer: agentsMayAnswer), forKey: .settings)
        try c.encodeIfPresent(you, forKey: .you); try c.encode(people, forKey: .people)
        try c.encode(invites, forKey: .invites); try c.encode(events, forKey: .events)
        try c.encode(P(words: words), forKey: .perms); try c.encode(Can(widen: canWiden, narrowOwn: canNarrowOwn), forKey: .can)
        try c.encode(level, forKey: .level)
    }

    public static func word(_ key: String, _ words: [String: String]) -> String {
        if let w = words[key], !w.isEmpty { return w.prefix(1).uppercased() + w.dropFirst() }
        switch key {
        case "read": return "Read messages"
        case "post": return "Post messages"
        case "thread": return "Reply in threads"
        case "react": return "React"
        case "pin": return "Pin messages"
        case "answer_on_mention": return "Answer on their own when mentioned"
        case "create_channels": return "Create channels"
        case "archive": return "Archive rooms"
        default: return key
        }
    }
}

public struct AccessToken: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var scopes: [String]
    public var createdAt: Date?
    public var lastUsedAt: Date?
    public var revokedAt: Date?
    public init(id: String, name: String, scopes: [String] = ["rooms"], createdAt: Date?, lastUsedAt: Date? = nil, revokedAt: Date? = nil) {
        self.id = id; self.name = name; self.scopes = scopes; self.createdAt = createdAt; self.lastUsedAt = lastUsedAt; self.revokedAt = revokedAt
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Token"
        if let list = try? c.decodeIfPresent([String].self, forKey: .scopes) { scopes = list }
        else { scopes = [(try? c.decodeIfPresent(String.self, forKey: .scopes)) ?? nil].compactMap { $0 } }
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? nil
        lastUsedAt = (try? c.decodeIfPresent(Date.self, forKey: .lastUsedAt)) ?? nil
        revokedAt = (try? c.decodeIfPresent(Date.self, forKey: .revokedAt)) ?? nil
    }
    public var revoked: Bool { revokedAt != nil }
}
