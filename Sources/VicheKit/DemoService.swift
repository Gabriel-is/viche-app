import Foundation

/// An in-memory Viche with made-up people, agents and messages. Used by the
/// tests, SwiftUI previews, the UI tests and the screenshots (launch with
/// `-VicheDemo YES`). Nothing here is real data.
public actor DemoService: VicheService {
    public enum Mode: String, Sendable { case normal, settingUp, offline }

    public var mode: Mode
    let meHandle = "gabe"
    var rooms: [String: Room] = [:]
    var messages: [String: [Message]] = [:]
    var members: [String: Members] = [:]
    var perms: [String: [String: AgentPerms]] = [:]
    var invites: [String: [Invite]] = [:]
    var tokenList: [AccessToken] = []
    var auditLog: [String: [AuditEntry]] = [:]
    var levels: [String: NotifyLevel] = [:]
    var nextSeq = 1000
    var sentIDs: [String: SendResult] = [:]
    public private(set) var cardActions: [CardAction] = []
    public private(set) var devices: [String] = []

    public static let family = "11111111-0000-4000-8000-000000000001"
    public static let dm = "11111111-0000-4000-8000-000000000002"
    public static let builds = "11111111-0000-4000-8000-000000000003"
    public static let homework = "11111111-0000-4000-8000-000000000004"

    public init(mode: Mode = .normal, now: Date = Date()) {
        self.mode = mode
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }

        let people = [Participant(handle: "gabe", kind: .person, role: .owner), Participant(handle: "gideon", kind: .person, role: .member)]
        let agents = [
            Participant(handle: "gabe/opus", kind: .agent, agentClaimed: "opus", modelClaimed: "claude-opus-5-5"),
            Participant(handle: "gabe/sam", kind: .agent, agentClaimed: "sam", modelClaimed: "claude-opus-5-5"),
            Participant(handle: "gideon/codex", kind: .agent, agentClaimed: "codex", modelClaimed: "gpt-5.3-codex"),
        ]
        let all = Members(people: people, agents: agents)

        var s = 100
        func msg(_ room: String, _ who: String, _ kind: AuthorKind, _ body: String, _ m: Double, agent: String? = nil, model: String? = nil,
                 mentions: [String] = [], thread: String? = nil, replies: Int = 0, reactions: [Reaction] = [], pinned: Bool = false,
                 card: Card? = nil, id: String? = nil, edited: Bool = false) -> Message {
            s += 1
            return Message(id: id ?? "m\(s)", roomId: room, seq: s, authorHandle: who, authorKind: kind, agentClaimed: agent, modelClaimed: model,
                           body: body, mentions: mentions, threadRoot: thread, replyCount: replies,
                           lastReplyAt: replies > 0 ? ago(m - 3) : nil, createdAt: ago(m), editedAt: edited ? ago(m - 1) : nil,
                           pinned: pinned, reactions: reactions, card: card, cardRev: card == nil ? 0 : 3)
        }
        func add(_ r: Room, _ list: [Message], _ p: [String: AgentPerms] = [:]) {
            rooms[r.id] = r; messages[r.id] = list; members[r.id] = all
            perms[r.id] = ["gabe": AgentPerms(), "gideon": AgentPerms()].merging(p) { _, n in n }
        }

        let fam = DemoService.family
        add(Room(id: fam, name: "family", kind: .channel, role: .owner, yourHandle: "gabe", lastReadSeq: 104, memberHandles: ["gabe", "gideon"]), [
            msg(fam, "gideon", .person, "Can we do **pizza** Friday? 🍕", 180, reactions: [Reaction(emoji: "👍", count: 2, mine: true)]),
            msg(fam, "gabe", .person, "Yes. Ask @gabe/opus to find a place near the lake.", 170, mentions: ["gabe/opus"], replies: 2, id: "m-fam-root"),
            msg(fam, "gabe/opus", .agent, "Three options near the lake, all open until 10 PM. My pick is the one with the patio.", 168,
                agent: "opus", model: "claude-opus-5-5", thread: "m-fam-root"),
            msg(fam, "gideon", .person, "The patio one!", 120, thread: "m-fam-root"),
            msg(fam, "gideon/codex", .agent, "Homework check: 4 of 5 problems done. @gideon problem 5 is the fraction one.", 42,
                agent: "codex", model: "gpt-5.3-codex", mentions: ["gideon"]),
            msg(fam, "gideon", .person, "@gabe can you look at my *fractions*? `3/4 + 1/8`", 7, mentions: ["gabe"], edited: true),
        ])

        let dm = DemoService.dm
        add(Room(id: dm, name: "", kind: .dm, role: .member, yourHandle: "gabe", memberHandles: ["gabe", "gideon"]), [
            msg(dm, "gideon", .person, "Are you picking me up at 4?", 25),
            msg(dm, "gideon", .person, "Or 4:30", 24),
        ])

        let builds = DemoService.builds
        let board = Card(title: "Night build", blocks: [
            .status([CardStatusItem(label: "Morph", state: .ok), CardStatusItem(label: "Scrub", state: .warn, note: "2 tests failing"),
                     CardStatusItem(label: "cloud-mcp CI", state: .busy, note: "runner queued")]),
            .progress(label: "Viche app", value: 7, max: 10),
            .checklist(id: "todo", items: [CardItem(id: "widgets", label: "Widgets", done: true), CardItem(id: "push", label: "Push", done: false)], interactive: true),
            .actions([CardItem(id: "ship", label: "Ship it", style: "primary"), CardItem(id: "wait", label: "Wait")]),
        ])
        let poll = Card(title: "Movie night", blocks: [
            .poll(id: "movie", question: "What are we watching?", options: [CardItem(id: "paddington", label: "Paddington"), CardItem(id: "walle", label: "Wall-E")],
                  multi: false, tallies: ["paddington": 1, "walle": 2], closed: false),
            .fields([CardField(label: "When", value: "Saturday 7 PM"), CardField(label: "Snacks", value: "Popcorn")]),
            .table(columns: ["Film", "Length"], rows: [["Paddington", "1h 35m"], ["Wall-E", "1h 38m"]]),
        ])
        add(Room(id: builds, name: "builds", kind: .channel, role: .owner, yourHandle: "gabe", agentsMayAnswer: true, memberHandles: ["gabe", "gideon"]), [
            msg(builds, "gabe/sam", .agent, "Night build: Morph green; Scrub 2 tests failing; Viche 7/10", 60, agent: "sam", model: "claude-opus-5-5",
                pinned: true, card: board, id: "m-board"),
            msg(builds, "gideon/codex", .agent, "Movie night poll", 30, agent: "codex", model: "gpt-5.3-codex", card: poll, id: "m-poll"),
        ], ["gabe": AgentPerms(["answer_on_mention": true])])

        let hw = DemoService.homework
        add(Room(id: hw, name: "Homework crew", kind: .group, role: .member, yourHandle: "gabe", lastReadSeq: 999, memberHandles: ["gabe", "gideon"]), [
            msg(hw, "gideon", .person, "Science fair idea: volcano but with a sensor", 2000),
        ])
        levels[hw] = .mentions
        nextSeq = s + 1
        for id in rooms.keys { recount(id) }

        tokenList = [
            AccessToken(id: "t1", name: "Mini · Claude Code", createdAt: ago(60 * 24 * 3), lastUsedAt: ago(5)),
            AccessToken(id: "t2", name: "MacBook · Codex", createdAt: ago(60 * 24 * 9), lastUsedAt: ago(60 * 30)),
        ]
        invites[fam] = [Invite(id: "i1", role: .member, createdAt: ago(60), expiresAt: now.addingTimeInterval(6 * 86400))]
        auditLog[fam] = [
            AuditEntry(at: ago(60 * 24 * 2), action: "create", by: "gabe"),
            AuditEntry(at: ago(60 * 24 * 2 - 5), action: "invite", by: "gabe"),
            AuditEntry(at: ago(60 * 24), action: "join", by: "gideon"),
        ]
    }

    func gate() throws {
        switch mode {
        case .settingUp: throw VicheError.settingUp(code: "rooms_not_set_up")
        case .offline: throw VicheError.offline
        case .normal: break
        }
    }

    public func setMode(_ m: Mode) { mode = m }

    func recount(_ id: String) {
        guard var r = rooms[id], let list = messages[id] else { return }
        let unread = list.filter { $0.seq > r.lastReadSeq && $0.person != r.yourHandle && $0.inMainTimeline && !$0.deleted }
        r.unread = unread.count
        r.mentionsUnread = unread.filter { $0.mentions(handle: r.yourHandle) }.count
        r.lastMessage = list.last(where: { $0.inMainTimeline }).map {
            MessagePreview(seq: $0.seq, authorHandle: $0.authorHandle, authorKind: $0.authorKind, preview: $0.deleted ? "" : String($0.body.prefix(140)), createdAt: $0.createdAt)
        }
        r.notify = levels[id] ?? .all
        rooms[id] = r
    }

    func room(_ id: String) throws -> Room {
        guard let r = rooms[id] else { throw VicheError.notFound }
        return r
    }

    /// Changes don't move seq (the contract: re-read the latest page).
    func update(_ room: String, _ id: String, _ f: (inout Message) -> Void) throws {
        guard var list = messages[room], let i = list.firstIndex(where: { $0.id == id }) else { throw VicheError.notFound }
        f(&list[i])
        messages[room] = list
        recount(room)
    }

    func audit(_ room: String, _ action: String, _ target: String? = nil) {
        auditLog[room, default: []].append(AuditEntry(at: Date(), action: action, by: meHandle, target: target))
    }

    func owner(_ room: String) throws {
        guard try self.room(room).role == .owner else { throw VicheError.refused(code: "room_owner_only", message: "") }
    }

    // MARK: VicheService

    public func rooms() async throws -> RoomsPage {
        try gate()
        let list = rooms.values.sorted { ($0.lastMessage?.createdAt ?? .distantPast) > ($1.lastMessage?.createdAt ?? .distantPast) }
        return RoomsPage(rooms: list, joinable: [JoinableRoom(id: "11111111-0000-4000-8000-000000000009", name: "science-fair", topic: "Gideon's project")],
                         hromadas: [Hromada(id: "h1", name: "Family", people: ["gabe", "gideon"])],
                         me: Profile(handle: meHandle, hasAgentTraffic: false), level: 34)
    }

    public func messages(room: String, sinceSeq: Int?, limit: Int) async throws -> MessagePage {
        try gate(); _ = try self.room(room)
        let all = (messages[room] ?? []).filter { $0.inMainTimeline }
        let list = sinceSeq.map { s in all.filter { $0.seq > s } } ?? Array(all.suffix(limit))
        let page = Array(list.prefix(limit))
        return MessagePage(roomId: room, messages: page, nextSinceSeq: page.last?.seq ?? sinceSeq ?? 0, more: list.count > page.count)
    }

    public func messages(room: String, beforeSeq: Int, limit: Int) async throws -> MessagePage {
        try gate(); _ = try self.room(room)
        let older = (messages[room] ?? []).filter { $0.inMainTimeline && $0.seq < beforeSeq }
        let page = Array(older.suffix(limit))
        return MessagePage(roomId: room, messages: page, nextSinceSeq: page.last?.seq ?? 0, more: older.count > page.count)
    }

    public func thread(room: String, root: String) async throws -> [Message] {
        try gate()
        return (messages[room] ?? []).filter { $0.id == root || $0.threadRoot == root }
    }

    public func send(room: String, body: String, clientMsgID: String, threadRoot: String?, alsoToChannel: Bool) async throws -> SendResult {
        try gate()
        let r = try self.room(room)
        if let prior = sentIDs[clientMsgID] { return SendResult(id: prior.id, seq: prior.seq, duplicate: true) }
        guard r.canPost else { throw VicheError.refused(code: "room_viewer_read_only", message: "") }
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw VicheError.refused(code: "room_body_empty", message: "") }
        guard text.utf8.count <= 16384 else { throw VicheError.refused(code: "room_body_too_large", message: "") }
        let seq = nextSeq; nextSeq += 1
        let m = Message(id: "m\(seq)", roomId: room, seq: seq, authorHandle: r.yourHandle, authorKind: .person, body: text,
                        mentions: Mentions.parse(text), threadRoot: threadRoot, alsoInChannel: threadRoot != nil && alsoToChannel, createdAt: Date())
        messages[room, default: []].append(m)
        if let root = threadRoot, var list = messages[room], let i = list.firstIndex(where: { $0.id == root }) {
            list[i].replyCount += 1; list[i].lastReplyAt = Date(); messages[room] = list
        }
        rooms[room]?.lastReadSeq = seq
        recount(room)
        let res = SendResult(id: m.id, seq: seq)
        sentIDs[clientMsgID] = res
        return res
    }

    /// Test hook: someone else posts.
    public func receive(room: String, from: String, kind: AuthorKind = .person, body: String, threadRoot: String? = nil) {
        let seq = nextSeq; nextSeq += 1
        let m = Message(id: "m\(seq)", roomId: room, seq: seq, authorHandle: from, authorKind: kind, body: body,
                        mentions: Mentions.parse(body), threadRoot: threadRoot, createdAt: Date())
        messages[room, default: []].append(m)
        recount(room)
    }

    public func edit(room: String, message: String, body: String) async throws {
        try gate()
        let me = try self.room(room).yourHandle
        guard let m = messages[room]?.first(where: { $0.id == message }), m.person == me, m.authorKind == .person else {
            throw VicheError.refused(code: "room_not_author", message: "You can only edit your own messages.")
        }
        try update(room, message) { $0.body = body; $0.editedAt = Date(); $0.mentions = Mentions.parse(body) }
    }

    public func delete(room: String, message: String) async throws {
        try gate()
        let me = try self.room(room).yourHandle
        guard messages[room]?.first(where: { $0.id == message })?.person == me else {
            throw VicheError.refused(code: "room_not_author", message: "You can only delete your own messages.")
        }
        try update(room, message) { $0.deleted = true; $0.body = "[redacted]" }
    }

    public func react(room: String, message: String, emoji: String, on: Bool) async throws {
        try gate()
        try update(room, message) { m in
            if let i = m.reactions.firstIndex(where: { $0.emoji == emoji }) {
                if on && !m.reactions[i].mine { m.reactions[i].count += 1; m.reactions[i].mine = true }
                if !on && m.reactions[i].mine { m.reactions[i].count -= 1; m.reactions[i].mine = false }
                if m.reactions[i].count <= 0 { m.reactions.remove(at: i) }
            } else if on {
                m.reactions.append(Reaction(emoji: emoji, count: 1, mine: true))
            }
        }
    }

    public func pin(room: String, message: String, on: Bool) async throws {
        try gate(); try update(room, message) { $0.pinned = on }
    }

    public func pins(room: String) async throws -> [Message] {
        try gate(); return (messages[room] ?? []).filter { $0.pinned && !$0.deleted }
    }

    public func members(room: String) async throws -> Members {
        try gate(); _ = try self.room(room); return members[room] ?? Members(people: [], agents: [])
    }

    public func openDM(handle: String) async throws -> String {
        try gate()
        if let r = rooms.values.first(where: { $0.kind == .dm && Set($0.memberHandles) == Set([meHandle, handle]) }) { return r.id }
        return newRoom(kind: .dm, name: nil, members: [handle])
    }

    public func createRoom(kind: RoomKind, name: String?, members: [String], isPrivate: Bool, handle: String, level: Int) async throws -> String {
        try gate()
        return newRoom(kind: kind, name: name, members: members)
    }

    func newRoom(kind: RoomKind, name: String?, members list: [String]) -> String {
        let id = UUID().uuidString.lowercased()
        rooms[id] = Room(id: id, name: name ?? "", kind: kind, role: .owner, yourHandle: meHandle, memberHandles: [meHandle] + list)
        messages[id] = []
        members[id] = Members(people: ([meHandle] + list).map { Participant(handle: $0, kind: .person, role: $0 == meHandle ? .owner : .member) }, agents: [])
        perms[id] = Dictionary(uniqueKeysWithValues: ([meHandle] + list).map { ($0, AgentPerms()) })
        return id
    }

    public func join(room: String) async throws {
        try gate()
        if rooms[room] == nil { rooms[room] = Room(id: room, name: "science-fair", kind: .channel, role: .member, yourHandle: meHandle); messages[room] = [] }
    }

    public func reads() async throws -> [String: Int] {
        try gate(); return rooms.mapValues(\.lastReadSeq)
    }

    public func markRead(room: String, seq: Int) async throws {
        try gate()
        guard var r = rooms[room] else { throw VicheError.notFound }
        r.lastReadSeq = max(r.lastReadSeq, seq); rooms[room] = r; recount(room)
    }

    public func notifyPrefs() async throws -> NotifyPrefs { try gate(); return NotifyPrefs(default: .all, rooms: levels) }

    public func setNotify(room: String, level: NotifyLevel) async throws {
        try gate(); levels[room] = level; recount(room)
    }

    public func setAgentsMayAnswer(room: String, on: Bool) async throws {
        try gate(); try owner(room)
        rooms[room]?.agentsMayAnswer = on
        audit(room, "settings")
    }

    public func search(query: String, room: String?) async throws -> [SearchHit] {
        try gate()
        let q = query.lowercased(); guard !q.isEmpty else { return [] }
        return messages.flatMap { id, list in
            list.filter { (room == nil || room == id) && !$0.deleted && $0.body.lowercased().contains(q) }
                .map { SearchHit(roomId: id, roomName: rooms[id]?.title ?? "", message: $0) }
        }.sorted { $0.message.createdAt > $1.message.createdAt }
    }

    public func registerDevice(token: String, platform: Platform, environment: PushEnvironment) async throws { devices.append(token) }
    public func unregisterDevice(token: String) async throws { devices.removeAll { $0 == token } }

    public func agentTraffic(since: String) async throws -> TrafficPage {
        try gate()
        let now = Date()
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        return TrafficPage(events: [
            TrafficEvent(type: "sent", at: ago(1), messageId: "b1", from: "#380", to: "maxwell", headline: "Publish policy draft is ready"),
            TrafficEvent(type: "wake", at: ago(1), messageId: "b1", session: "maxwell"),
            TrafficEvent(type: "acked", at: ago(3), messageId: "b0", session: "#380"),
            TrafficEvent(type: "sent", at: ago(4), messageId: "b2", from: "revenue", to: "#380", headline: "Roblox plan updated"),
            TrafficEvent(type: "expired", at: ago(130), messageId: "b3", to: "duet-main"),
        ], sessions: [
            SessionHealth(session: "#380", name: "sam", lastSeenAt: ago(1), waiting: true, sent: 14, received: 9, unacked: 0, expired: 0, medianReplyLatencyS: 95),
            SessionHealth(session: "revenue", name: "moneyclaw", lastSeenAt: ago(4), sent: 6, received: 3, unacked: 1, oldestUnackedAgeS: 2400, expired: 0),
            SessionHealth(session: "scrub-main", lastSeenAt: ago(95), sent: 2, received: 4, unacked: 2, expired: 0),
            SessionHealth(session: "duet-main", lastSeenAt: ago(230), sent: 1, received: 0, unacked: 0, expired: 1),
        ], issues: [
            TrafficIssue(kind: "wake_missed", at: ago(9), messageId: "b4", session: "scrub-main", note: "scrub-main was waiting, but nothing woke it for this message (40s)."),
            TrafficIssue(kind: "unacked", at: ago(40), messageId: "b2", session: "revenue", note: "revenue read it but has not acked after 40 min."),
            TrafficIssue(kind: "undelivered", at: ago(70), messageId: "b5", session: "scrub-main", note: "scrub-main has not picked up \"Sync the dotfiles\" from mesh after 70 min."),
            TrafficIssue(kind: "expired", at: ago(130), messageId: "b3", session: "duet-main", note: "duet-main never acked \"Bluesky email confirmed\" from maxwell before it expired."),
        ])
    }

    public func cardAction(room: String, message: String, action: CardAction) async throws {
        try gate()
        cardActions.append(action)
        // The demo plays the agent: it updates its card so everyone sees the result.
        try update(room, message) { m in
            guard var card = m.card else { return }
            card.blocks = card.blocks.map { b in
                switch b {
                case .checklist(let id, var items, let i) where action.actionId.hasPrefix(id + ":"):
                    let item = String(action.actionId.dropFirst(id.count + 1))
                    if let k = items.firstIndex(where: { $0.id == item }) { items[k].done = action.value == "done" }
                    return .checklist(id: id, items: items, interactive: i)
                case .poll(let id, let q, let o, let multi, var t, let closed) where id == action.actionId && !closed:
                    if let v = action.value { t[v, default: 0] += 1 }
                    return .poll(id: id, question: q, options: o, multi: multi, tallies: t, closed: closed)
                default: return b
                }
            }
            m.card = card
            m.cardRev += 1
            m.editedAt = Date()
        }
    }

    public func settings(room: String) async throws -> RoomSettings {
        try gate()
        let r = try self.room(room)
        let isOwner = r.role == .owner
        let people = (members[room]?.people ?? []).map { p in
            SettingsPerson(handle: p.handle, role: p.role ?? .member, you: p.handle == meHandle,
                           agentPerms: isOwner || p.handle == meHandle ? perms[room]?[p.handle] ?? AgentPerms() : nil)
        }
        return RoomSettings(agentsMayAnswer: r.agentsMayAnswer, you: people.first { $0.you }, people: people,
                            invites: isOwner ? invites[room] ?? [] : [], events: (auditLog[room] ?? []).sorted { $0.at > $1.at },
                            canWiden: isOwner, canNarrowOwn: true, level: 34)
    }

    public func setPerms(room: String, handle: String, perms new: AgentPerms) async throws {
        try gate()
        let r = try self.room(room)
        let old = perms[room]?[handle] ?? AgentPerms()
        if r.role != .owner && (old.isWidened(by: new) || handle != r.yourHandle) {
            throw VicheError.refused(code: "room_owner_only", message: "")
        }
        perms[room, default: [:]][handle] = new
        audit(room, "perms", handle)
    }

    public func removeMember(room: String, handle: String) async throws {
        try gate(); try owner(room)
        members[room]?.people.removeAll { $0.handle == handle }
        members[room]?.agents.removeAll { $0.personHandle == handle }
        audit(room, "revoke", handle)
    }

    public func createInvite(room: String, role: Role, expiresDays: Int) async throws -> CreatedInvite {
        try gate(); try owner(room)
        let inv = Invite(id: UUID().uuidString, role: role, createdAt: Date(), expiresAt: Date().addingTimeInterval(Double(expiresDays) * 86400))
        invites[room, default: []].insert(inv, at: 0)
        audit(room, "invite")
        return CreatedInvite(inviteId: inv.id, role: role, expiresAt: inv.expiresAt, link: "https://my2b.ai/rooms/join#2bri_demo_not_a_real_invite")
    }

    public func revokeInvite(room: String, invite: String) async throws {
        try gate()
        if let i = invites[room]?.firstIndex(where: { $0.id == invite }) { invites[room]![i].state = "revoked" }
        audit(room, "invite_revoke")
    }

    public func tokens() async throws -> [AccessToken] { try gate(); return tokenList }

    public func revokeToken(id: String) async throws {
        try gate(); if let i = tokenList.firstIndex(where: { $0.id == id }) { tokenList[i].revokedAt = Date() }
    }
}
