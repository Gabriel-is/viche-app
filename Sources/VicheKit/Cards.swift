import Foundation

/// An agent-made card: a small piece of declarative UI posted in a
/// conversation (a status board, checklist, poll, decision buttons, a progress
/// meter, a small table). It is data: the app draws it natively from a fixed
/// set of block types and never renders HTML, images or anything remote.
/// Unknown block types are shown as a quiet "can't show this part" line.
///
/// The schema follows my2b doc specs/bus-rooms.md (the web client draws the
/// same JSON); docs/api.md lists the fields this version reads.
public struct Card: Codable, Hashable, Sendable {
    public static let maxBlocks = 40
    public static let maxText = 2000
    public static let maxTableRows = 20
    public static let maxTableColumns = 6
    public static let maxOptions = 12

    public var version: Int
    public var title: String?
    public var blocks: [CardBlock]
    /// Bumped by the agent each time it updates the card.
    public var revision: Int

    public init(version: Int = 1, title: String? = nil, blocks: [CardBlock], revision: Int = 1) {
        self.version = version; self.title = title.map { Card.clip($0, 200) }
        self.blocks = Array(blocks.prefix(Card.maxBlocks)); self.revision = revision
    }

    enum CodingKeys: String, CodingKey { case version = "v", title, blocks, revision }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        title = try c.decodeIfPresent(String.self, forKey: .title).map { Card.clip($0, 200) }
        // One bad block must not lose the whole card.
        var list = try c.nestedUnkeyedContainer(forKey: .blocks)
        var out: [CardBlock] = []
        while !list.isAtEnd && out.count < Card.maxBlocks {
            if let b = try? list.decode(CardBlock.self) { out.append(b) } else {
                _ = try? list.decode(Skip.self); out.append(.unsupported(type: "?"))
            }
        }
        blocks = out
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 1
    }

    private struct Skip: Decodable {}

    static func clip(_ s: String, _ n: Int = Card.maxText) -> String {
        s.count > n ? String(s.prefix(n)) + "…" : s
    }
}

public enum CardTone: String, Codable, Sendable {
    case neutral, ok, warn, bad
    public init(from decoder: Decoder) throws {
        self = CardTone(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .neutral
    }
}

public struct CardItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var done: Bool
    public var votes: Int
    public var style: String?

    public init(id: String, label: String, done: Bool = false, votes: Int = 0, style: String? = nil) {
        self.id = id; self.label = Card.clip(label, 200); self.done = done; self.votes = votes; self.style = style
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = Card.clip(try c.decodeIfPresent(String.self, forKey: .label) ?? "", 200)
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        votes = try c.decodeIfPresent(Int.self, forKey: .votes) ?? 0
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
    case text(String, style: String)
    case status(label: String, value: String, tone: CardTone)
    case checklist(id: String, items: [CardItem], editable: Bool)
    case poll(id: String, question: String, options: [CardItem], mine: String?, closed: Bool)
    case buttons(id: String, items: [CardItem])
    case progress(label: String, value: Double, caption: String?)
    case table(columns: [String], rows: [[String]])
    case divider
    case unsupported(type: String)

    enum K: String, CodingKey {
        case type, text, style, label, value, tone, id, items, editable, question, options, mine, closed, caption, columns, rows
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let type = try c.decode(String.self, forKey: .type)
        func str(_ k: K, _ n: Int = Card.maxText) -> String { Card.clip((try? c.decodeIfPresent(String.self, forKey: k)) ?? "" , n) }
        switch type {
        case "text":
            self = .text(str(.text), style: str(.style, 20).isEmpty ? "body" : str(.style, 20))
        case "status":
            self = .status(label: str(.label, 120), value: str(.value, 200), tone: (try? c.decode(CardTone.self, forKey: .tone)) ?? .neutral)
        case "checklist":
            self = .checklist(id: str(.id, 64), items: Array(uniqueItems((try? c.decode([CardItem].self, forKey: .items)) ?? []).prefix(50)),
                              editable: (try? c.decode(Bool.self, forKey: .editable)) ?? true)
        case "poll":
            self = .poll(id: str(.id, 64), question: str(.question, 300),
                         options: Array(uniqueItems((try? c.decode([CardItem].self, forKey: .options)) ?? []).prefix(Card.maxOptions)),
                         mine: try? c.decodeIfPresent(String.self, forKey: .mine),
                         closed: (try? c.decode(Bool.self, forKey: .closed)) ?? false)
        case "buttons":
            self = .buttons(id: str(.id, 64), items: Array(uniqueItems((try? c.decode([CardItem].self, forKey: .items)) ?? []).prefix(Card.maxOptions)))
        case "progress":
            let v = (try? c.decode(Double.self, forKey: .value)) ?? 0
            self = .progress(label: str(.label, 120), value: v.isFinite ? min(max(v, 0), 1) : 0,
                             caption: (try? c.decodeIfPresent(String.self, forKey: .caption)).flatMap { $0.map { Card.clip($0, 200) } })
        case "table":
            let cols = Array(((try? c.decode([String].self, forKey: .columns)) ?? []).prefix(Card.maxTableColumns)).map { Card.clip($0, 60) }
            let rows = Array(((try? c.decode([[String]].self, forKey: .rows)) ?? []).prefix(Card.maxTableRows))
                .map { Array($0.prefix(Card.maxTableColumns)).map { Card.clip($0, 120) } }
            self = .table(columns: cols, rows: rows)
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
        case .status(let l, let v, let tone):
            try c.encode("status", forKey: .type); try c.encode(l, forKey: .label); try c.encode(v, forKey: .value); try c.encode(tone, forKey: .tone)
        case .checklist(let id, let items, let e):
            try c.encode("checklist", forKey: .type); try c.encode(id, forKey: .id); try c.encode(items, forKey: .items); try c.encode(e, forKey: .editable)
        case .poll(let id, let q, let o, let mine, let closed):
            try c.encode("poll", forKey: .type); try c.encode(id, forKey: .id); try c.encode(q, forKey: .question)
            try c.encode(o, forKey: .options); try c.encodeIfPresent(mine, forKey: .mine); try c.encode(closed, forKey: .closed)
        case .buttons(let id, let items): try c.encode("buttons", forKey: .type); try c.encode(id, forKey: .id); try c.encode(items, forKey: .items)
        case .progress(let l, let v, let cap):
            try c.encode("progress", forKey: .type); try c.encode(l, forKey: .label); try c.encode(v, forKey: .value); try c.encodeIfPresent(cap, forKey: .caption)
        case .table(let cols, let rows): try c.encode("table", forKey: .type); try c.encode(cols, forKey: .columns); try c.encode(rows, forKey: .rows)
        case .divider: try c.encode("divider", forKey: .type)
        case .unsupported(let t): try c.encode(t, forKey: .type)
        }
    }
}

/// A tap on a card, sent back to the agent that posted it.
public struct CardAction: Codable, Hashable, Sendable {
    /// The block's id (a poll, checklist or button row).
    public var block: String
    /// The item tapped (button id, poll option id, checklist item id).
    public var item: String
    /// For a checklist: the new done state.
    public var value: Bool?
    /// The card revision the person was looking at.
    public var revision: Int

    public init(block: String, item: String, value: Bool? = nil, revision: Int) {
        self.block = block; self.item = item; self.value = value; self.revision = revision
    }
}

// MARK: Settings and permissions

/// What a person's agents may do in one room. Only an owner (a person) can
/// widen it; members can narrow their own agents.
public struct AgentPolicy: Codable, Hashable, Identifiable, Sendable {
    public var personHandle: String
    public var mayPost: Bool
    public var mayAnswerWhenMentioned: Bool
    public var mayPostCards: Bool
    public var id: String { personHandle }
    public init(personHandle: String, mayPost: Bool = true, mayAnswerWhenMentioned: Bool = false, mayPostCards: Bool = true) {
        self.personHandle = personHandle; self.mayPost = mayPost
        self.mayAnswerWhenMentioned = mayAnswerWhenMentioned; self.mayPostCards = mayPostCards
    }

    /// True if `new` allows anything `self` doesn't (only an owner may do that).
    public func isWidened(by new: AgentPolicy) -> Bool {
        (!mayPost && new.mayPost) || (!mayAnswerWhenMentioned && new.mayAnswerWhenMentioned) || (!mayPostCards && new.mayPostCards)
    }
}

public struct Invite: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var role: Role
    public var createdAt: Date
    public var expiresAt: Date
    public var used: Bool
    public var revoked: Bool
    public init(id: String, role: Role, createdAt: Date, expiresAt: Date, used: Bool = false, revoked: Bool = false) {
        self.id = id; self.role = role; self.createdAt = createdAt; self.expiresAt = expiresAt; self.used = used; self.revoked = revoked
    }
    public var isActive: Bool { !used && !revoked && expiresAt > Date() }
}

public struct CreatedInvite: Codable, Hashable, Sendable {
    public var invite: Invite
    /// Shown once; the server keeps only a hash.
    public var acceptLink: String
    public init(invite: Invite, acceptLink: String) { self.invite = invite; self.acceptLink = acceptLink }
}

public struct AccessToken: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var scope: String
    public var createdAt: Date
    public var lastUsedAt: Date?
    public var revoked: Bool
    public init(id: String, label: String, scope: String, createdAt: Date, lastUsedAt: Date? = nil, revoked: Bool = false) {
        self.id = id; self.label = label; self.scope = scope; self.createdAt = createdAt; self.lastUsedAt = lastUsedAt; self.revoked = revoked
    }
}

public struct AuditEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var at: Date
    public var actor: String
    public var action: String
    public var target: String?
    public init(id: String, at: Date, actor: String, action: String, target: String? = nil) {
        self.id = id; self.at = at; self.actor = actor; self.action = action; self.target = target
    }

    /// "gabe invited a member", "gabe removed gideon"...
    public var sentence: String {
        let t = target.map { " " + $0 } ?? ""
        switch action {
        case "create": return "\(actor) created the room"
        case "invite": return "\(actor) made an invite\(t)"
        case "invite_revoke": return "\(actor) cancelled an invite"
        case "join": return "\(actor) joined"
        case "leave": return "\(actor) left"
        case "revoke": return "\(actor) removed\(t)"
        case "role": return "\(actor) changed the role of\(t)"
        case "settings": return "\(actor) changed the room's settings\(t)"
        case "agent_policy": return "\(actor) changed what agents may do\(t)"
        case "redact": return "\(actor) deleted a message"
        case "archive": return "\(actor) archived the room"
        default: return "\(actor): \(action)\(t)"
        }
    }
}
