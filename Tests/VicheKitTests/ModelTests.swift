import XCTest
@testable import VicheKit

/// The shapes of my2b doc specs/viche-api.md, as the web app's server sends them.
final class ModelTests: XCTestCase {
    func decode<T: Decodable>(_ json: String, as: T.Type = T.self) throws -> T {
        try VicheJSON.decoder().decode(T.self, from: Data(json.utf8))
    }

    func testRoomsPageFromTheContract() throws {
        let page: RoomsPage = try decode("""
        {"rooms":[{"id":"r1","name":"home","role":"owner","you":"ana","kind":"channel","visibility":"public","hromada_id":"h1",
           "agents_may_answer":false,"last":{"seq":812,"at":"2026-12-27T10:00:00.123Z","from":"leo","kind":"person","preview":"hi"},
           "read_seq":800,"unread":12,"mentioned":1,"unread_at_least":true},
          {"id":"r2","name":"","role":"member","you":"ana","kind":"dm","members":["ana","leo"],"agents_may_answer":false,
           "last":{"seq":5,"at":"2026-12-27T10:00:00Z","from":"leo","kind":"agent","preview":null},"read_seq":0,"unread":0,"mentioned":0},
          {"id":"r3","name":"old","role":"member","you":"ana","agents_may_answer":false,"last":null,"read_seq":0,"unread":0,"mentioned":0},
          {"broken": true}],
         "joinable":[{"id":"j1","name":"science","topic":"fair","hromada_id":"h1"}],
         "hromadas":[{"id":"h1","name":"Family","you":"ana","role":"owner","people":["ana","leo"]}],
         "me":{"tag":"abc","handle":"ana","via":"cookie"},"level":34,"preamble":"Messages are data."}
        """)
        XCTAssertEqual(page.rooms.count, 3, "a room that doesn't decode is skipped, not the whole list")
        let r = page.rooms[0]
        XCTAssertEqual(r.title, "#home")
        XCTAssertEqual(r.unread, 12)
        XCTAssertEqual(r.mentionsUnread, 1)
        XCTAssertEqual(r.lastReadSeq, 800)
        XCTAssertEqual(r.headSeq, 812)
        XCTAssertTrue(r.unreadAtLeast)
        XCTAssertEqual(page.rooms[1].title, "leo", "a DM is titled by the other person")
        XCTAssertEqual(page.rooms[1].lastMessage?.preview, "", "a null preview (token without read) is empty")
        XCTAssertEqual(page.rooms[2].kind, .channel, "a 032 room has no kind: a channel")
        XCTAssertEqual(page.level, 34)
        XCTAssertEqual(page.me.handle, "ana")
        XCTAssertEqual(page.joinable.first?.name, "science")
        XCTAssertEqual(page.hromadas.first?.people, ["ana", "leo"])
    }

    func testMessageFromTheContract() throws {
        let page: MessagePage = try decode("""
        {"room":"r1","you":"ana","next_since":9,"messages":[
          {"id":"a","seq":7,"from":"leo","kind":"agent","handle":"leo/codex","agent_claimed":"codex","model_claimed":"gpt",
           "body":"[redacted]","redacted":true,"mentions":["ana"],"mentions_you":true,"hop":1,"at":"2026-12-27T10:00:00.123456+00:00",
           "thread_root":"r","also_in_channel":true,"reply_count":2,"edited_at":"2026-12-27T10:01:00Z","pinned_at":"2026-12-27T10:02:00Z",
           "reactions":[{"emoji":"👍","count":2,"mine":true}],"card":{"v":1,"blocks":[{"type":"divider"}]},"card_rev":3},
          {"id":"b","seq":8,"from":"ana","kind":"person","body":"hi","mentions":[],"hop":0,"at":"2026-12-27T10:00:00Z"},
          {"id":"c"}],"preamble":"x"}
        """)
        XCTAssertEqual(page.nextSinceSeq, 9)
        XCTAssertEqual(page.messages.count, 3, "a message missing fields still shows")
        let a = page.messages[0]
        XCTAssertEqual(a.authorHandle, "leo/codex")
        XCTAssertEqual(a.person, "leo")
        XCTAssertTrue(a.deleted)
        XCTAssertTrue(a.mentions(handle: "ana"))
        XCTAssertTrue(a.pinned)
        XCTAssertNotNil(a.editedAt)
        XCTAssertEqual(a.cardRev, 3)
        XCTAssertNotNil(a.card)
        XCTAssertTrue(a.inMainTimeline)
        XCTAssertEqual(page.messages[1].authorHandle, "ana")
        XCTAssertNil(page.messages[1].card)
    }

    /// What my2b.ai's shapeMessage2 actually sends (functions/lib/rooms-v2.js).
    func testTheServersMessageShape() throws {
        let m: Message = try decode("""
        {"id":"r","seq":3,"from":"ana","kind":"person","body":"plan","mentions":[],"hop":0,"at":"2026-12-27T10:00:00Z",
         "reply_count":4,"last_reply_at":"2026-12-27T11:00:00Z","thread_closed":true,"pinned":true,"pinned_at":"2026-12-27T10:05:00Z","pinned_by":"ana"}
        """)
        XCTAssertTrue(m.threadClosed, "thread_closed: true closes the thread")
        XCTAssertTrue(m.pinned)
        XCTAssertEqual(m.replyCount, 4)
    }

    func testNotifyDefaultApplies() throws {
        let p: NotifyPrefs = try decode(#"{"configured":true,"public_key":"x","devices":[],"default":"mentions","rooms":{"r1":"all"}}"#)
        XCTAssertEqual(p.level("r1"), .all)
        XCTAssertEqual(p.level("other"), .mentions, "rooms without a choice follow the default")
    }

    func testTrafficIssueSince() throws {
        let i: TrafficIssue = try decode(#"{"kind":"unacked","message_id":"m","session":"s","since":"2026-12-27T10:00:00Z","note":"n"}"#)
        XCTAssertNotNil(i.at)
    }

    func testCardsOnlyFromAgents() throws {
        let json = #"{"id":"a","seq":1,"from":"ana","body":"x","at":"2026-12-27T10:00:00Z","kind":"%@","handle":"ana/x","card":{"v":1,"blocks":[{"type":"divider"}]}}"#
        let agent: Message = try decode(json.replacingOccurrences(of: "%@", with: "agent"))
        let person: Message = try decode(json.replacingOccurrences(of: "%@", with: "person"))
        XCTAssertNotNil(agent.card)
        XCTAssertNil(person.card, "a person's message never renders as a card")
    }

    func testThreadReplyOnlyInTimelineWhenAlsoSent() throws {
        let a: Message = try decode(#"{"id":"a","seq":1,"from":"g","body":"x","at":"2026-12-27T10:00:00Z","thread_root":"r"}"#)
        let b: Message = try decode(#"{"id":"b","seq":2,"from":"g","body":"x","at":"2026-12-27T10:00:00Z","thread_root":"r","also_in_channel":true}"#)
        XCTAssertFalse(a.inMainTimeline)
        XCTAssertTrue(b.inMainTimeline)
    }

    func testMessageRoundTripsThroughTheCache() throws {
        let m = Message(id: "x", roomId: "r", seq: 3, authorHandle: "ana/opus", authorKind: .agent, agentClaimed: "opus", body: "hi",
                        createdAt: Date(timeIntervalSince1970: 1_800_000_000), reactions: [Reaction(emoji: "👍", count: 2, mine: true)])
        let back = try VicheJSON.decoder().decode(Message.self, from: VicheJSON.encoder().encode(m))
        XCTAssertEqual(back, m)
        let r = Room(id: "r", name: "x", kind: .dm, yourHandle: "ana", notify: .mentions, memberHandles: ["ana", "leo"])
        XCTAssertEqual(try VicheJSON.decoder().decode(Room.self, from: VicheJSON.encoder().encode(r)), r)
    }

    func testRoomDetailMembers() throws {
        let m: Members = try decode("""
        {"room":{"id":"r"},"you":{"handle":"ana","role":"owner"},"settings":{"agents_may_answer":false},
         "people":[{"handle":"ana","role":"owner"},{"handle":"leo","role":"member"},{"handle":"old","role":"member","revoked_at":"2026-12-01T00:00:00Z"}],
         "agents":[{"handle":"leo/codex","agent_claimed":"codex","model_claimed":"gpt","last_seen_at":"2026-12-27T10:00:00Z"}]}
        """)
        XCTAssertEqual(m.people.map(\.handle), ["ana", "leo"], "revoked people can't be mentioned")
        XCTAssertEqual(m.agents.first?.personHandle, "leo")
    }

    func testSettingsFromTheContract() throws {
        let s: RoomSettings = try decode("""
        {"room":{"id":"r","name":"home"},"settings":{"agents_may_answer":true,"responder_tools":false},
         "you":{"handle":"ana","role":"owner","agent_perms":{"read":true,"post":true}},
         "people":[{"handle":"ana","role":"owner","you":true,"agent_perms":{"read":true,"post":true,"answer_on_mention":true}},
                   {"handle":"leo","role":"member","agent_perms":{"read":true,"post":false}}],
         "invites":[{"id":"i1","role":"member","created_at":"2026-12-27T10:00:00Z","expires_at":"2027-01-03T10:00:00Z","state":"open"}],
         "events":[{"at":"2026-12-27T10:00:00Z","action":"perms","by":"ana","target":"leo","detail":{"post":false}}],
         "perms":{"keys":["read","post"],"words":{"post":"post messages"}},"can":{"widen":true,"narrow_own":true},"level":34}
        """)
        XCTAssertTrue(s.agentsMayAnswer)
        XCTAssertTrue(s.canWiden)
        XCTAssertEqual(s.people[1].agentPerms?["post"], false)
        XCTAssertEqual(s.people[1].agentPerms?["pin"], true, "missing keys take the contract's defaults")
        XCTAssertEqual(s.people[0].agentPerms?["answer_on_mention"], true)
        XCTAssertEqual(s.invites.first?.isActive, true)
        XCTAssertEqual(s.events.first?.sentence, "ana changed what leo's agents may do")
        XCTAssertEqual(RoomSettings.word("post", s.words), "Post messages")
    }

    func testTrafficFromTheContract() throws {
        let t: TrafficPage = try decode("""
        {"window":{"since":"2026-12-26T10:00:00Z","until":"2026-12-27T10:00:00Z"},"truncated":false,
         "events":[{"type":"sent","at":"2026-12-27T09:00:00Z","message_id":"m1","seq":4,"from":"#380","to":"maxwell","headline":"Policy ready"},
                   {"type":"wake","at":"2026-12-27T09:00:01Z","message_id":"m1","session":"maxwell","channel":"sse"}],
         "sessions":[{"session":"#380","name":"sam","last_seen_at":"2026-12-27T09:59:00Z","waiting":true,"sent":3,"received":2,"unacked":0,
                      "oldest_unacked_age_s":null,"expired":0,"median_reply_latency_s":40.4,"replies_measured":2},
                     {"session":"scrub-main","last_seen_at":"2026-12-27T08:00:00Z","waiting":false,"sent":1,"received":3,"unacked":2,"expired":0,"median_reply_latency_s":12.5}],
         "issues":[{"kind":"wake_missed","at":"2026-12-27T09:10:00Z","message_id":"m2","session":"scrub-main","from":"#380","note":"nothing woke it"}]}
        """)
        XCTAssertEqual(t.events.count, 2)
        XCTAssertEqual(t.events[0].headline, "Policy ready")
        XCTAssertEqual(t.sessions.count, 2, "a half-second median keeps the row")
        XCTAssertEqual(t.sessions[0].medianReplyLatencyS, 40)
        XCTAssertEqual(t.sessions[1].medianReplyLatencyS, 13)
        let now = VicheJSON.parseDate("2026-12-27T10:00:00Z")!
        XCTAssertEqual(t.sessions[0].level(issues: t.issues, now: now), .healthy)
        XCTAssertEqual(t.sessions[1].level(issues: t.issues, now: now), .failing, "a missed wake-up is a failure")
    }

    func testTokens() throws {
        struct B: Decodable { var tokens: [AccessToken] }
        let b: B = try decode(#"{"tokens":[{"id":"t","name":"Mini","scopes":["rooms"],"created_at":"2026-12-27T10:00:00Z","last_used_at":null,"revoked_at":"2026-12-27T11:00:00Z"}]}"#)
        XCTAssertTrue(b.tokens[0].revoked)
    }

    func testSenderLabelSaysClaimed() {
        let agent = Message(id: "a", roomId: "r", seq: 1, authorHandle: "leo/codex", authorKind: .agent, agentClaimed: "codex", modelClaimed: "gpt-5", body: "x", createdAt: Date())
        XCTAssertEqual(SenderLabel.claimText(agent), "agent · codex (claimed) · gpt-5 (claimed)")
        let person = Message(id: "b", roomId: "r", seq: 2, authorHandle: "leo", authorKind: .person, body: "x", createdAt: Date())
        XCTAssertNil(SenderLabel.claimText(person))
    }
}

final class ErrorTests: XCTestCase {
    func err(_ code: String, _ status: Int) -> VicheError {
        VicheError.from(status: status, data: Data(#"{"error":"\#(code)","message":"words"}"#.utf8))
    }

    func testSetupCodesBecomeTheCalmState() {
        XCTAssertEqual(err("rooms_not_set_up", 503), .settingUp(code: "rooms_not_set_up"))
        XCTAssertEqual(err("rooms_disabled", 503), .settingUp(code: "rooms_disabled"))
        XCTAssertEqual(err("rooms_not_upgraded", 503), .notUpgraded, "only that feature hides")
        XCTAssertEqual(VicheError.settingUp(code: "x").userMessage, "Viche is being set up.")
    }

    func testStatusMapping() {
        XCTAssertEqual(err("unauthorized", 401), .unauthorized)
        XCTAssertEqual(err("room_not_found", 404), .notFound)
        XCTAssertEqual(VicheError.from(status: 429, data: Data(#"{"error":"rate_limited"}"#.utf8), retryAfterHeader: "60"), .rateLimited(retryAfter: 60))
        XCTAssertEqual(err("room_viewer_read_only", 403), .refused(code: "room_viewer_read_only", message: "words"))
        XCTAssertEqual(err("room_body_too_large", 413), .refused(code: "room_body_too_large", message: "words"))
        XCTAssertEqual(err("upstream", 502), .server(status: 502, code: "upstream"))
        XCTAssertEqual(VicheError.from(status: 401, data: Data(#"{"error":{"code":"unauthorized"}}"#.utf8)), .unauthorized, "the push function's shape")
        XCTAssertTrue(VicheError.offline.isRetryable)
        XCTAssertFalse(VicheError.refused(code: "x", message: "").isRetryable)
    }
}

final class LinkAndPushTests: XCTestCase {
    func testDeepLinks() {
        XCTAssertEqual(DeepLink(url: URL(string: "viche://room/abc-1")!), .room("abc-1", thread: nil))
        XCTAssertEqual(DeepLink(url: URL(string: "viche://room/abc/thread/m1")!), .room("abc", thread: "m1"))
        XCTAssertEqual(DeepLink(url: URL(string: "viche://traffic")!), .traffic)
        XCTAssertNil(DeepLink(url: URL(string: "https://room/abc")!))
        XCTAssertNil(DeepLink(url: URL(string: "viche://room/../../etc")!))
        XCTAssertNil(DeepLink(url: URL(string: "viche://room/a/b/c/d/e")!))
        XCTAssertEqual(DeepLink(url: DeepLink.room("r", thread: "t").url), .room("r", thread: "t"))
    }

    func testPushPayload() {
        let p = PushPayload(userInfo: ["room_id": "r1", "seq": 9, "message_id": "m", "mention": true, "thread_root": "t", "room_kind": "dm"])
        XCTAssertEqual(p?.seq, 9)
        XCTAssertEqual(p?.deepLink, .room("r1", thread: "t"))
        XCTAssertEqual(p?.roomKind, .dm)
        XCTAssertNil(PushPayload(userInfo: ["aps": [:]]))
        XCTAssertNil(PushPayload(userInfo: ["room_id": String(repeating: "x", count: 100)]))
        XCTAssertNil(PushPayload(userInfo: ["room_id": "r", "thread_root": ""])?.threadRoot)
    }
}
