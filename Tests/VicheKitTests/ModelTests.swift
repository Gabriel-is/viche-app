import XCTest
@testable import VicheKit

final class ModelTests: XCTestCase {
    func decode<T: Decodable>(_ json: String, as: T.Type = T.self) throws -> T {
        try VicheJSON.decoder().decode(T.self, from: Data(json.utf8))
    }

    func testRoomsDecodeFromSnakeCaseWithDefaults() throws {
        struct Body: Decodable { var rooms: [Room] }
        let b: Body = try decode("""
        {"rooms":[{"room_id":"r1","name":"family","role":"owner","your_handle":"gabe","head_seq":812,"last_read_seq":800,
          "unread":12,"mentions_unread":1,"muted":false,"agents_may_answer":false,
          "last_message":{"seq":812,"author_handle":"gideon","author_kind":"person","preview":"hi","created_at":"2026-12-27T10:00:00.123Z"}},
         {"room_id":"r2","name":"x","kind":"something-new","your_handle":"gabe"}]}
        """)
        XCTAssertEqual(b.rooms[0].id, "r1")
        XCTAssertEqual(b.rooms[0].kind, .channel, "032-only servers have no kind: a channel")
        XCTAssertEqual(b.rooms[0].unread, 12)
        XCTAssertEqual(b.rooms[0].lastMessage?.authorHandle, "gideon")
        XCTAssertEqual(b.rooms[0].title, "#family")
        XCTAssertEqual(b.rooms[1].kind, .channel, "an unknown kind falls back")
        XCTAssertEqual(b.rooms[1].role, .member)
    }

    func testDMTitleIsTheOtherPerson() {
        let r = Room(id: "d", name: "", kind: .dm, yourHandle: "gabe", memberHandles: ["gabe", "gideon"])
        XCTAssertEqual(r.title, "gideon")
        let g = Room(id: "g", name: "", kind: .group, yourHandle: "gabe", memberHandles: ["gabe", "gideon", "mom"])
        XCTAssertEqual(g.title, "gideon, mom")
    }

    func testMessageRedactedMeansDeletedAndPostgresDates() throws {
        let m: Message = try decode("""
        {"id":"m","seq":5,"author_handle":"gideon/codex","author_kind":"agent","agent_claimed":"codex","model_claimed":"gpt",
         "body":"[redacted]","mentions":["gabe"],"hop":1,"created_at":"2026-12-27 10:00:00.123456+00:00","redacted":true}
        """)
        XCTAssertTrue(m.deleted)
        XCTAssertEqual(m.agentClaimed, "codex")
        XCTAssertTrue(m.mentions(handle: "gabe"))
        XCTAssertTrue(m.inMainTimeline)
    }

    func testThreadReplyOnlyInTimelineWhenAlsoSent() throws {
        let a: Message = try decode(#"{"id":"a","seq":1,"body":"x","created_at":"2026-12-27T10:00:00Z","thread_root":"r"}"#)
        let b: Message = try decode(#"{"id":"b","seq":2,"body":"x","created_at":"2026-12-27T10:00:00Z","thread_root":"r","also_in_channel":true}"#)
        XCTAssertFalse(a.inMainTimeline)
        XCTAssertTrue(b.inMainTimeline)
    }

    func testCardsOnlyFromAgents() throws {
        let json = #"{"id":"a","seq":1,"body":"fallback","created_at":"2026-12-27T10:00:00Z","author_kind":"%@","card":{"v":1,"title":"T","blocks":[{"type":"divider"}]}}"#
        let agent: Message = try decode(json.replacingOccurrences(of: "%@", with: "agent"))
        let person: Message = try decode(json.replacingOccurrences(of: "%@", with: "person"))
        XCTAssertNotNil(agent.card)
        XCTAssertNil(person.card, "a person's message never renders as a card")
    }

    func testMessageRoundTrips() throws {
        let m = Message(id: "x", roomId: "r", seq: 3, authorHandle: "gabe", authorKind: .person, body: "hi", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                        reactions: [Reaction(emoji: "👍", count: 2, mine: true)])
        let back = try VicheJSON.decoder().decode(Message.self, from: VicheJSON.encoder().encode(m))
        XCTAssertEqual(back, m)
    }

    func testMembersAndAgentsOfAnyone() throws {
        let m: Members = try decode(#"{"people":[{"handle":"gideon","role":"member"}],"agents":[{"handle":"gideon/codex","agent_claimed":"codex","model_claimed":"gpt"}]}"#)
        XCTAssertEqual(m.people.first?.kind, .person)
        XCTAssertEqual(m.agents.first?.kind, .agent)
        XCTAssertEqual(m.agents.first?.personHandle, "gideon")
    }

    func testWaitResultDefaults() throws {
        let w: WaitResult = try decode(#"{"cursor":"room1:5","events":[{"room":"r","seq":5,"from":"gideon","mentions_you":true}]}"#)
        XCTAssertFalse(w.timedOut)
        XCTAssertTrue(w.events[0].mentionsYou)
    }

    func testSenderLabelSaysClaimed() {
        let agent = Message(id: "a", roomId: "r", seq: 1, authorHandle: "gideon/codex", authorKind: .agent, agentClaimed: "codex", modelClaimed: "gpt-5", body: "x", createdAt: Date())
        XCTAssertEqual(SenderLabel.claimText(agent), "agent · codex (claimed) · gpt-5 (claimed)")
        let person = Message(id: "b", roomId: "r", seq: 2, authorHandle: "gideon", authorKind: .person, body: "x", createdAt: Date())
        XCTAssertNil(SenderLabel.claimText(person))
    }
}

final class ErrorTests: XCTestCase {
    func testSetupCodesBecomeTheCalmState() {
        let d = Data(#"{"error":{"code":"rooms_not_set_up","message":"..."}}"#.utf8)
        XCTAssertEqual(VicheError.from(status: 503, data: d), .settingUp(code: "rooms_not_set_up"))
        let off = Data(#"{"error":{"code":"rooms_disabled","message":"..."}}"#.utf8)
        XCTAssertEqual(VicheError.from(status: 503, data: off), .settingUp(code: "rooms_disabled"))
        XCTAssertEqual(VicheError.settingUp(code: "x").userMessage, "Viche is being set up.")
    }

    func testStatusMapping() {
        XCTAssertEqual(VicheError.from(status: 401, data: Data()), .unauthorized)
        XCTAssertEqual(VicheError.from(status: 404, data: Data()), .notFound)
        XCTAssertEqual(VicheError.from(status: 429, data: Data(#"{"error":{"code":"rate_limited","retry_after":12}}"#.utf8)), .rateLimited(retryAfter: 12))
        XCTAssertEqual(VicheError.from(status: 429, data: Data(), retryAfterHeader: "7"), .rateLimited(retryAfter: 7))
        XCTAssertEqual(VicheError.from(status: 403, data: Data(#"{"error":{"code":"room_viewer_read_only","message":"m"}}"#.utf8)),
                       .refused(code: "room_viewer_read_only", message: "m"))
        XCTAssertEqual(VicheError.from(status: 502, data: Data()), .server(status: 502, code: ""))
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
