import Foundation

/// An in-memory Viche with made-up people, agents and messages. Used by the
/// tests, SwiftUI previews, the UI tests and the screenshots (launch with
/// `-VicheDemo YES`). Nothing here is real data.
public actor DemoService: VicheService {
    public enum Mode: String, Sendable { case normal, settingUp, offline }

    public var mode: Mode
    var me = Profile(handle: "gabe", isOwner: true)
    var rooms: [String: Room] = [:]
    var messages: [String: [Message]] = [:]
    var members: [String: Members] = [:]
    var policies: [String: [AgentPolicy]] = [:]
    var invites: [String: [Invite]] = [:]
    var tokenList: [AccessToken] = []
    var auditLog: [String: [AuditEntry]] = [:]
    var nextSeq = 1000
    var sentIDs: [String: SendResult] = [:]
    public private(set) var cardActions: [CardAction] = []
    public private(set) var devices: [String] = []
    var pendingEvents: [WaitEvent] = []

    public init(mode: Mode = .normal, now: Date = Date()) {
        self.mode = mode
        let t0 = now
        func ago(_ m: Double) -> Date { t0.addingTimeInterval(-m * 60) }

        let people = [Participant(handle: "gabe", kind: .person, role: .owner), Participant(handle: "gideon", kind: .person, role: .member)]
        let agents = [
            Participant(handle: "gabe/opus", kind: .agent, agentClaimed: "opus", modelClaimed: "claude-opus-5-5"),
            Participant(handle: "gabe/sam", kind: .agent, agentClaimed: "sam", modelClaimed: "claude-opus-5-5"),
            Participant(handle: "gideon/codex", kind: .agent, agentClaimed: "codex", modelClaimed: "gpt-5.3-codex"),
        ]
        let all = Members(people: people, agents: agents)

        func add(_ r: Room, _ list: [Message]) {
            var room = r
            room.headSeq = list.map(\.seq).max() ?? 0
            room.lastMessage = list.last(where: { $0.inMainTimeline }).map {
                MessagePreview(seq: $0.seq, authorHandle: $0.authorHandle, authorKind: $0.authorKind, preview: String($0.body.prefix(140)), createdAt: $0.createdAt)
            }
            rooms[room.id] = room
            messages[room.id] = list
            members[room.id] = all
            policies[room.id] = [AgentPolicy(personHandle: "gabe", mayAnswerWhenMentioned: room.agentsMayAnswer), AgentPolicy(personHandle: "gideon")]
        }

        var s = 100
        func msg(_ room: String, _ who: String, _ kind: AuthorKind, _ body: String, _ m: Double, agent: String? = nil, model: String? = nil,
                 mentions: [String] = [], thread: String? = nil, replies: Int = 0, reactions: [Reaction] = [], pinned: Bool = false,
                 card: Card? = nil, id: String? = nil, edited: Bool = false) -> Message {
            s += 1
            return Message(id: id ?? "m\(s)", roomId: room, seq: s, authorHandle: who, authorKind: kind, agentClaimed: agent, modelClaimed: model,
                           kind: card == nil ? "text" : "card", body: body, mentions: mentions, threadRoot: thread, replyCount: replies,
                           lastReplyAt: replies > 0 ? ago(m - 3) : nil, createdAt: ago(m), editedAt: edited ? ago(m - 1) : nil,
                           pinned: pinned, reactions: reactions, card: card)
        }

        let fam = "11111111-0000-4000-8000-000000000001"
        add(Room(id: fam, name: "family", kind: .channel, role: .owner, yourHandle: "gabe", lastReadSeq: 104, memberHandles: ["gabe", "gideon"]), [
            msg(fam, "gideon", .person, "Can we do **pizza** Friday? 🍕", 180, reactions: [Reaction(emoji: "👍", count: 2, mine: true)]),
            msg(fam, "gabe", .person, "Yes. Ask @gabe/opus to find a place near the lake.", 170, mentions: ["gabe/opus"], id: "m-fam-root"),
            msg(fam, "gabe/opus", .agent, "Three options near the lake, all open until 10 PM. My pick is the one with the patio.", 168,
                agent: "opus", model: "claude-opus-5-5", thread: "m-fam-root"),
            msg(fam, "gideon", .person, "The patio one!", 120, thread: "m-fam-root"),
            msg(fam, "gideon/codex", .agent, "Homework check: 4 of 5 problems done. @gideon problem 5 is the fraction one.", 42,
                agent: "codex", model: "gpt-5.3-codex", mentions: ["gideon"]),
            msg(fam, "gideon", .person, "@gabe can you look at my *fractions*? `3/4 + 1/8`", 7, mentions: ["gabe"], edited: true),
        ])
        // The thread root shows its replies.
        if var list = messages[fam], let i = list.firstIndex(where: { $0.id == "m-fam-root" }) {
            list[i].replyCount = 2; list[i].lastReplyAt = ago(120); messages[fam] = list
        }

        let dm = "11111111-0000-4000-8000-000000000002"
        add(Room(id: dm, name: "", kind: .dm, role: .member, yourHandle: "gabe", lastReadSeq: 0, memberHandles: ["gabe", "gideon"]), [
            msg(dm, "gideon", .person, "Are you picking me up at 4?", 25),
            msg(dm, "gideon", .person, "Or 4:30", 24),
        ])

        let builds = "11111111-0000-4000-8000-000000000003"
        let board = Card(title: "Night build", blocks: [
            .status(label: "Morph", value: "Green", tone: .ok),
            .status(label: "Scrub", value: "2 tests failing", tone: .warn),
            .progress(label: "Viche app", value: 0.7, caption: "7 of 10 steps"),
            .checklist(id: "todo", items: [CardItem(id: "a", label: "Widgets", done: true), CardItem(id: "b", label: "Push", done: false)], editable: true),
            .buttons(id: "decide", items: [CardItem(id: "ship", label: "Ship it", style: "primary"), CardItem(id: "wait", label: "Wait")]),
        ], revision: 3)
        let poll = Card(title: "Movie night", blocks: [
            .poll(id: "movie", question: "What are we watching?", options: [CardItem(id: "a", label: "Paddington", votes: 1), CardItem(id: "b", label: "Wall-E", votes: 2)], mine: "b", closed: false),
            .table(columns: ["Film", "Length"], rows: [["Paddington", "1h 35m"], ["Wall-E", "1h 38m"]]),
        ])
        add(Room(id: builds, name: "builds", kind: .channel, role: .owner, yourHandle: "gabe", lastReadSeq: 0, agentsMayAnswer: true, memberHandles: ["gabe", "gideon"]), [
            msg(builds, "gabe/sam", .agent, "Night build status (Morph: green; Scrub: 2 tests failing; Viche: 70%)", 60, agent: "sam", model: "claude-opus-5-5",
                pinned: true, card: board, id: "m-board"),
            msg(builds, "gideon/codex", .agent, "Movie night poll", 30, agent: "codex", model: "gpt-5.3-codex", card: poll),
        ])

        let hw = "11111111-0000-4000-8000-000000000004"
        add(Room(id: hw, name: "Homework crew", kind: .group, role: .member, yourHandle: "gabe", lastReadSeq: 999, muted: true, memberHandles: ["gabe", "gideon"]), [
            msg(hw, "gideon", .person, "Science fair idea: volcano but with a sensor", 2000),
        ])
        nextSeq = s + 1
        for id in rooms.keys { recount(id) }

        tokenList = [
            AccessToken(id: "t1", label: "Mini · Claude Code", scope: "rooms", createdAt: ago(60 * 24 * 3), lastUsedAt: ago(5)),
            AccessToken(id: "t2", label: "MacBook · Codex", scope: "rooms", createdAt: ago(60 * 24 * 9), lastUsedAt: ago(60 * 30)),
        ]
        invites[fam] = [Invite(id: "i1", role: .member, createdAt: ago(60), expiresAt: t0.addingTimeInterval(6 * 86400))]
        auditLog[fam] = [
            AuditEntry(id: "e1", at: ago(60 * 24 * 2), actor: "gabe", action: "create"),
            AuditEntry(id: "e2", at: ago(60 * 24 * 2 - 5), actor: "gabe", action: "invite", target: "a member"),
            AuditEntry(id: "e3", at: ago(60 * 24), actor: "gideon", action: "join"),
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
        let unread = list.filter { $0.seq > r.lastReadSeq && $0.authorHandle != r.yourHandle && $0.inMainTimeline && !$0.deleted }
        r.unread = unread.count
        r.mentionsUnread = unread.filter { $0.mentions(handle: r.yourHandle) }.count
        r.headSeq = list.map(\.seq).max() ?? 0
        r.lastMessage = list.last(where: { $0.inMainTimeline && !$0.deleted }).map {
            MessagePreview(seq: $0.seq, authorHandle: $0.authorHandle, authorKind: $0.authorKind, preview: String($0.body.prefix(140)), createdAt: $0.createdAt)
        }
        rooms[id] = r
    }

    func room(_ id: String) throws -> Room {
        guard let r = rooms[id] else { throw VicheError.notFound }
        return r
    }

    func update(_ room: String, _ id: String, _ f: (inout Message) -> Void) throws {
        guard var list = messages[room], let i = list.firstIndex(where: { $0.id == id }) else { throw VicheError.notFound }
        f(&list[i]); list[i].seq = nextSeq; nextSeq += 1
        list.sort { $0.seq < $1.seq }
        messages[room] = list
        recount(room)
    }

    // MARK: VicheService

    public func me() async throws -> Profile { try gate(); return me }

    public func rooms() async throws -> [Room] {
        try gate()
        return rooms.values.sorted { ($0.lastMessage?.createdAt ?? .distantPast) > ($1.lastMessage?.createdAt ?? .distantPast) }
    }

    public func messages(room: String, sinceSeq: Int?, limit: Int) async throws -> MessagePage {
        try gate(); _ = try self.room(room)
        let all = (messages[room] ?? []).filter { $0.inMainTimeline }
        let list = sinceSeq.map { s in all.filter { $0.seq > s } } ?? Array(all.suffix(limit))
        let page = Array(list.prefix(limit))
        return MessagePage(roomId: room, messages: page, nextSinceSeq: page.last?.seq ?? sinceSeq ?? 0, more: list.count > page.count)
    }

    public func thread(room: String, root: String) async throws -> [Message] {
        try gate()
        let all = messages[room] ?? []
        return all.filter { $0.id == root || $0.threadRoot == root }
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
        var rr = rooms[room]!; rr.lastReadSeq = seq; rooms[room] = rr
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
        let me = rooms[room]?.yourHandle ?? ""
        pendingEvents.append(WaitEvent(room: room, seq: seq, from: from, authorKind: kind, mentionsYou: m.mentions(handle: me), threadRoot: threadRoot))
    }

    public func edit(room: String, message: String, body: String) async throws {
        try gate()
        let me = try self.room(room).yourHandle
        guard messages[room]?.first(where: { $0.id == message })?.authorHandle == me else { throw VicheError.refused(code: "not_author", message: "You can only edit your own messages.") }
        try update(room, message) { $0.body = body; $0.editedAt = Date(); $0.mentions = Mentions.parse(body) }
    }

    public func delete(room: String, message: String) async throws {
        try gate()
        let me = try self.room(room).yourHandle
        guard messages[room]?.first(where: { $0.id == message })?.authorHandle == me else { throw VicheError.refused(code: "not_author", message: "You can only delete your own messages.") }
        try update(room, message) { $0.deleted = true; $0.body = "" }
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

    public func directory() async throws -> [Participant] {
        try gate()
        var seen = Set<String>(); var out: [Participant] = []
        for m in members.values { for p in m.everyone where seen.insert(p.handle).inserted { out.append(p) } }
        return out.sorted { $0.handle < $1.handle }
    }

    public func createConversation(kind: RoomKind, name: String?, handles: [String]) async throws -> Room {
        try gate()
        if kind == .dm, let other = handles.first,
           let existing = rooms.values.first(where: { $0.kind == .dm && Set($0.memberHandles) == Set([me.handle, other]) }) {
            return existing
        }
        let id = UUID().uuidString.lowercased()
        let r = Room(id: id, name: name ?? "", kind: kind, role: .owner, yourHandle: me.handle, memberHandles: [me.handle] + handles)
        rooms[id] = r; messages[id] = []
        members[id] = Members(people: ([me.handle] + handles).map { Participant(handle: $0, kind: .person, role: $0 == me.handle ? .owner : .member) }, agents: [])
        return r
    }

    public func markRead(room: String, seq: Int) async throws {
        try gate()
        guard var r = rooms[room] else { throw VicheError.notFound }
        r.lastReadSeq = max(r.lastReadSeq, seq); rooms[room] = r; recount(room)
    }

    public func setMuted(room: String, muted: Bool) async throws {
        try gate(); guard var r = rooms[room] else { throw VicheError.notFound }; r.muted = muted; rooms[room] = r
    }

    public func setAgentsMayAnswer(room: String, on: Bool) async throws {
        try gate(); guard var r = rooms[room] else { throw VicheError.notFound }
        guard r.role == .owner else { throw VicheError.refused(code: "room_owner_only", message: "") }
        r.agentsMayAnswer = on; rooms[room] = r
    }

    public func search(query: String, room: String?) async throws -> [SearchHit] {
        try gate()
        let q = query.lowercased(); guard !q.isEmpty else { return [] }
        return messages.flatMap { id, list in
            list.filter { (room == nil || room == id) && !$0.deleted && $0.body.lowercased().contains(q) }
                .map { SearchHit(roomId: id, roomName: rooms[id]?.title ?? "", message: $0) }
        }.sorted { $0.message.createdAt > $1.message.createdAt }
    }

    public func wait(cursor: String?, timeoutSeconds: Int) async throws -> WaitResult {
        try gate()
        if pendingEvents.isEmpty {
            try await Task.sleep(nanoseconds: UInt64(min(timeoutSeconds, 1)) * 1_000_000_000)
        }
        let ev = pendingEvents; pendingEvents = []
        return WaitResult(cursor: "demo:\(nextSeq)", timedOut: ev.isEmpty, events: ev)
    }

    public func registerDevice(token: String, platform: Platform, environment: PushEnvironment) async throws { devices.append(token) }
    public func unregisterDevice(token: String) async throws { devices.removeAll { $0 == token } }

    public func agentTraffic(cursor: String?) async throws -> TrafficPage {
        try gate()
        guard me.isOwner else { throw VicheError.refused(code: "owner_only", message: "") }
        let now = Date()
        func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        return TrafficPage(cursor: "t1", events: [
            TrafficEvent(id: "a1", at: ago(1), kind: .send, session: "#380 sam", peer: "maxwell", status: .ok, headline: "Publish policy draft is ready"),
            TrafficEvent(id: "a2", at: ago(2), kind: .wake, session: "scrub-main", peer: nil, status: .failed, headline: "Wake-up failed: listener not running"),
            TrafficEvent(id: "a3", at: ago(4), kind: .receive, session: "revenue", peer: "#380 sam", status: .unacked, headline: "Roblox plan updated"),
            TrafficEvent(id: "a4", at: ago(9), kind: .ack, session: "#380 sam", peer: "revenue", status: .ok, headline: "Acked: Roblox plan"),
            TrafficEvent(id: "a5", at: ago(130), kind: .send, session: "duet-main", peer: "maxwell", status: .expired, headline: "Bluesky email confirmed"),
            TrafficEvent(id: "a6", at: ago(140), kind: .send, session: "mesh", peer: "pc", status: .undelivered, headline: "Sync the dotfiles"),
        ], sessions: [
            SessionHealth(session: "#380 sam", lastSeenAt: ago(1), sent: 14, received: 9, unacked: 0, undelivered: 0, expired: 0, failedWakes: 0, level: .healthy),
            SessionHealth(session: "revenue", lastSeenAt: ago(4), sent: 6, received: 3, unacked: 1, undelivered: 0, expired: 0, failedWakes: 0, level: .attention),
            SessionHealth(session: "scrub-main", lastSeenAt: ago(95), sent: 2, received: 4, unacked: 2, undelivered: 0, expired: 0, failedWakes: 3, level: .failing),
            SessionHealth(session: "duet-main", lastSeenAt: ago(230), sent: 1, received: 0, unacked: 0, undelivered: 0, expired: 1, failedWakes: 0, level: .idle),
        ])
    }

    public func cardAction(room: String, message: String, action: CardAction) async throws {
        try gate()
        cardActions.append(action)
        try update(room, message) { m in
            guard var card = m.card else { return }
            card.blocks = card.blocks.map { b in
                switch b {
                case .checklist(let id, var items, let e) where id == action.block:
                    if let i = items.firstIndex(where: { $0.id == action.item }) { items[i].done = action.value ?? !items[i].done }
                    return .checklist(id: id, items: items, editable: e)
                case .poll(let id, let q, var opts, let mine, let closed) where id == action.block && !closed:
                    if let old = mine, let i = opts.firstIndex(where: { $0.id == old }) { opts[i].votes -= 1 }
                    if let i = opts.firstIndex(where: { $0.id == action.item }) { opts[i].votes += 1 }
                    return .poll(id: id, question: q, options: opts, mine: action.item, closed: closed)
                default: return b
                }
            }
            card.revision += 1
            m.card = card
        }
    }

    public func setRole(room: String, handle: String, role: Role) async throws {
        try gate()
        guard rooms[room]?.role == .owner else { throw VicheError.refused(code: "room_owner_only", message: "") }
        guard var m = members[room], let i = m.people.firstIndex(where: { $0.handle == handle }) else { throw VicheError.notFound }
        m.people[i].role = role; members[room] = m
        auditLog[room, default: []].append(AuditEntry(id: UUID().uuidString, at: Date(), actor: me.handle, action: "role", target: "\(handle) to \(role.rawValue)"))
    }

    public func removeMember(room: String, handle: String) async throws {
        try gate()
        guard rooms[room]?.role == .owner else { throw VicheError.refused(code: "room_owner_only", message: "") }
        members[room]?.people.removeAll { $0.handle == handle }
        members[room]?.agents.removeAll { $0.personHandle == handle }
        auditLog[room, default: []].append(AuditEntry(id: UUID().uuidString, at: Date(), actor: me.handle, action: "revoke", target: handle))
    }

    public func agentPolicy(room: String) async throws -> [AgentPolicy] { try gate(); return policies[room] ?? [] }

    public func setAgentPolicy(room: String, policy: AgentPolicy) async throws {
        try gate()
        let r = try self.room(room)
        let old = policies[room]?.first { $0.personHandle == policy.personHandle } ?? AgentPolicy(personHandle: policy.personHandle, mayPost: false, mayAnswerWhenMentioned: false, mayPostCards: false)
        if old.isWidened(by: policy) && r.role != .owner { throw VicheError.refused(code: "room_owner_only", message: "") }
        if r.role != .owner && policy.personHandle != r.yourHandle { throw VicheError.refused(code: "room_owner_only", message: "") }
        var list = policies[room] ?? []
        if let i = list.firstIndex(where: { $0.personHandle == policy.personHandle }) { list[i] = policy } else { list.append(policy) }
        policies[room] = list
        auditLog[room, default: []].append(AuditEntry(id: UUID().uuidString, at: Date(), actor: me.handle, action: "agent_policy", target: "for \(policy.personHandle)"))
    }

    public func invites(room: String) async throws -> [Invite] { try gate(); return invites[room] ?? [] }

    public func createInvite(room: String, role: Role, expiresDays: Int) async throws -> CreatedInvite {
        try gate()
        guard rooms[room]?.role == .owner else { throw VicheError.refused(code: "room_owner_only", message: "") }
        let inv = Invite(id: UUID().uuidString, role: role, createdAt: Date(), expiresAt: Date().addingTimeInterval(Double(expiresDays) * 86400))
        invites[room, default: []].append(inv)
        return CreatedInvite(invite: inv, acceptLink: "https://my2b.ai/rooms/join#2bri_demo_not_a_real_invite")
    }

    public func revokeInvite(room: String, invite: String) async throws {
        try gate()
        if let i = invites[room]?.firstIndex(where: { $0.id == invite }) { invites[room]![i].revoked = true }
    }

    public func tokens() async throws -> [AccessToken] { try gate(); return tokenList }

    public func revokeToken(id: String) async throws {
        try gate(); if let i = tokenList.firstIndex(where: { $0.id == id }) { tokenList[i].revoked = true }
    }

    public func audit(room: String) async throws -> [AuditEntry] {
        try gate(); return (auditLog[room] ?? []).sorted { $0.at > $1.at }
    }
}
