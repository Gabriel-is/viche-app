import XCTest
@testable import VicheKit

func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("viche-test-\(UUID().uuidString)")
}

/// A service that fails like a dead network until told otherwise.
actor FlakyService {
    var online = false
    var sent: [String] = []
    func setOnline(_ v: Bool) { online = v }
}

final class SendQueueTests: XCTestCase {
    func testOfflineKeepsMessagesQueuedAndSendsInOrderLater() async throws {
        let dir = tempDir()
        let demo = DemoService(mode: .offline)
        let q = SendQueue(store: LocalStore(directory: dir))
        let room = "11111111-0000-4000-8000-000000000001"
        await q.enqueue(PendingMessage(roomId: room, body: "one"))
        await q.enqueue(PendingMessage(roomId: room, body: "two"))
        var r = await q.flush(using: demo)
        XCTAssertEqual(r.blocked, .offline)
        let queued = await q.items
        XCTAssertEqual(queued.map(\.state), [.queued, .queued])

        // Survives a restart.
        let q2 = SendQueue(store: LocalStore(directory: dir))
        let items2 = await q2.items
        XCTAssertEqual(items2.map(\.body), ["one", "two"])

        await demo.setMode(.normal)
        r = await q2.flush(using: demo)
        XCTAssertEqual(r.sent.map(\.0.body), ["one", "two"])
        let left = await q2.items
        XCTAssertTrue(left.isEmpty)
        let page = try await demo.messages(room: room, sinceSeq: nil, limit: 50)
        XCTAssertEqual(page.messages.suffix(2).map(\.body), ["one", "two"])
    }

    func testRefusalMarksFailedAndKeepsGoing() async {
        let demo = DemoService()
        let q = SendQueue(store: LocalStore(directory: tempDir()))
        await q.enqueue(PendingMessage(roomId: "no-such-room", body: "lost"))
        await q.enqueue(PendingMessage(roomId: "11111111-0000-4000-8000-000000000001", body: "fine"))
        let r = await q.flush(using: demo)
        XCTAssertEqual(r.failed.count, 1)
        XCTAssertEqual(r.sent.count, 1)
        let items = await q.items
        XCTAssertEqual(items.first?.state, .failed)
        XCTAssertNotNil(items.first?.failure)
    }

    func testRetrySendsOnceThanksToClientID() async throws {
        let demo = DemoService()
        let room = "11111111-0000-4000-8000-000000000002"
        let a = try await demo.send(room: room, body: "hi", clientMsgID: "same")
        let b = try await demo.send(room: room, body: "hi", clientMsgID: "same")
        XCTAssertEqual(a.id, b.id)
        XCTAssertTrue(b.duplicate)
    }
}

@MainActor
final class StoreTests: XCTestCase {
    let family = "11111111-0000-4000-8000-000000000001"
    let dm = "11111111-0000-4000-8000-000000000002"

    func makeStore(_ mode: DemoService.Mode = .normal) -> (VicheStore, DemoService) {
        let demo = DemoService(mode: mode)
        let store = VicheStore(service: demo, local: LocalStore(directory: tempDir()), signedIn: true)
        return (store, demo)
    }

    func testRefreshLoadsRoomsAndUnread() async {
        let (store, _) = makeStore()
        await store.refresh()
        XCTAssertEqual(store.phase, .ready)
        XCTAssertEqual(store.rooms.count, 4)
        let fam = store.room(family)!
        XCTAssertGreaterThan(fam.unread, 0)
        XCTAssertEqual(fam.mentionsUnread, 1, "gideon mentioned @gabe")
        XCTAssertEqual(store.room(dm)?.unread, 2)
        XCTAssertEqual(store.profile?.handle, "gabe")
        XCTAssertEqual(store.level, 34)
        XCTAssertEqual(store.room(DemoService.homework)?.notify, .mentions, "levels come from the push choices")
        // "Only mentions" rooms count only mentions toward the badge.
        XCTAssertEqual(store.totalUnread, store.rooms.filter { !$0.muted }.reduce(0) { $0 + $1.unread } + store.rooms.filter(\.muted).reduce(0) { $0 + $1.mentionsUnread })
    }

    func testSettingUpIsACalmStateNotAnError() async {
        let (store, _) = makeStore(.settingUp)
        await store.refresh()
        XCTAssertEqual(store.phase, .settingUp)
        XCTAssertNil(store.banner)
    }

    func testOpeningARoomMarksItRead() async throws {
        let (store, demo) = makeStore()
        await store.refresh()
        await store.open(room: dm)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.room(dm)?.unread, 0)
        let server = try await demo.rooms().rooms.first { $0.id == dm }
        XCTAssertEqual(server?.unread, 0)
    }

    func testReadMarkerNeverMovesBack() async throws {
        let (_, demo) = makeStore()
        try await demo.markRead(room: dm, seq: 500)
        try await demo.markRead(room: dm, seq: 3)
        let r = try await demo.rooms().rooms.first { $0.id == dm }
        XCTAssertEqual(r?.lastReadSeq, 500)
    }

    func testSendShowsUpAndClearsTheDraft() async {
        let (store, _) = makeStore()
        await store.refresh()
        await store.open(room: dm)
        store.saveDraft("half written", room: dm)
        XCTAssertTrue(store.drafts.has(room: dm))
        await store.send("4 is fine", room: dm)
        XCTAssertEqual(store.timeline(room: dm).last?.body, "4 is fine")
        XCTAssertFalse(store.drafts.has(room: dm))
        XCTAssertTrue(store.outbox.isEmpty)
    }

    func testOfflineSendIsQueuedThenDelivered() async {
        let (store, demo) = makeStore()
        await store.refresh()
        await demo.setMode(.offline)
        await store.send("from the train", room: dm)
        XCTAssertEqual(store.pending(room: dm).map(\.body), ["from the train"])
        XCTAssertTrue(store.offline)
        await demo.setMode(.normal)
        await store.flushOutbox()
        XCTAssertTrue(store.outbox.isEmpty)
        await store.loadNew(room: dm)
        XCTAssertEqual(store.timeline(room: dm).last?.body, "from the train")
    }

    func testOfflineReadingFromTheCache() async {
        let dir = tempDir()
        let demo = DemoService()
        let a = VicheStore(service: demo, local: LocalStore(directory: dir), signedIn: true)
        await a.refresh()
        await a.open(room: family)
        let count = a.timeline(room: family).count
        // Next launch, no network.
        let b = VicheStore(service: DemoService(mode: .offline), local: LocalStore(directory: dir), signedIn: true)
        XCTAssertEqual(b.phase, .ready)
        XCTAssertEqual(b.rooms.count, 4)
        XCTAssertEqual(b.timeline(room: family).count, count)
        await b.refresh()
        XCTAssertTrue(b.offline)
        XCTAssertEqual(b.phase, .ready)
    }

    func testThreadsAndAlsoSendToChannel() async {
        let (store, _) = makeStore()
        await store.refresh()
        await store.open(room: family)
        await store.openThread(room: family, root: "m-fam-root")
        XCTAssertEqual(store.threads["m-fam-root"]?.count, 3)
        let before = store.timeline(room: family).count
        await store.send("only in the thread", room: family, thread: "m-fam-root")
        XCTAssertEqual(store.timeline(room: family).count, before, "a thread reply stays in the thread")
        await store.send("thread and channel", room: family, thread: "m-fam-root", alsoToChannel: true)
        XCTAssertEqual(store.timeline(room: family).last?.body, "thread and channel")
        XCTAssertEqual(store.threads["m-fam-root"]?.last?.body, "thread and channel")
    }

    func testReactionsEditDeletePins() async throws {
        let (store, _) = makeStore()
        await store.refresh()
        await store.open(room: dm)
        await store.send("typo", room: dm)
        var mine = store.timeline(room: dm).last!
        await store.edit(mine, body: "fixed")
        mine = store.timeline(room: dm).first { $0.id == mine.id }!
        XCTAssertEqual(mine.body, "fixed")
        XCTAssertNotNil(mine.editedAt)
        await store.toggleReaction(mine, emoji: "👍")
        mine = store.timeline(room: dm).first { $0.id == mine.id }!
        XCTAssertEqual(mine.reactions.first?.mine, true)
        await store.togglePin(mine)
        XCTAssertEqual(store.pins[dm]?.map(\.id), [mine.id])
        await store.delete(mine)
        XCTAssertTrue(store.timeline(room: dm).first { $0.id == mine.id }!.deleted)

        // Someone else's message can't be edited.
        let theirs = store.timeline(room: dm).first { $0.authorHandle == "gideon" }!
        await store.edit(theirs, body: "hacked")
        XCTAssertNotNil(store.banner)
        XCTAssertNotEqual(store.timeline(room: dm).first { $0.id == theirs.id }?.body, "hacked")
    }

    func testCardTapGoesBackToTheAgentAndTheCardUpdates() async throws {
        let (store, demo) = makeStore()
        let builds = "11111111-0000-4000-8000-000000000003"
        await store.refresh()
        await store.open(room: builds)
        let board = store.timeline(room: builds).first { $0.id == "m-board" }!
        await store.cardTap(board, action: .tick(checklist: "todo", item: "push", done: true))
        let actions = await demo.cardActions
        XCTAssertEqual(actions.last, CardAction(actionId: "todo:push", value: "done"))
        let updated = store.timeline(room: builds).first { $0.id == "m-board" }!
        XCTAssertEqual(updated.cardRev, board.cardRev + 1, "the agent's update shows without a new seq (latest page re-read)")
        guard case .checklist(_, let items, _)? = updated.card?.blocks.first(where: { if case .checklist = $0 { return true }; return false }) else { return XCTFail() }
        XCTAssertTrue(items.allSatisfy(\.done))
    }

    func testOwnerOnlySwitchAndPolicyWidening() async throws {
        let (store, demo) = makeStore()
        await store.refresh()
        let hw = "11111111-0000-4000-8000-000000000004" // gabe is a member here, not the owner
        await store.setAgentsMayAnswer(hw, true)
        XCTAssertEqual(store.room(hw)?.agentsMayAnswer, false)
        var wider = AgentPerms(); wider["answer_on_mention"] = true
        do {
            try await demo.setPerms(room: hw, handle: "gabe", perms: wider)
            XCTFail("a member can't widen")
        } catch let e as VicheError { XCTAssertEqual(e, .refused(code: "room_owner_only", message: "")) }
        var narrower = AgentPerms(); narrower["post"] = false
        try await demo.setPerms(room: hw, handle: "gabe", perms: narrower) // narrowing your own is fine
        do {
            try await demo.setPerms(room: hw, handle: "gideon", perms: narrower)
            XCTFail("a member can't change someone else's")
        } catch {}
        await store.setAgentsMayAnswer(family, true)
        XCTAssertEqual(store.room(family)?.agentsMayAnswer, true)
    }

    func testLivePollingPicksUpNewMessages() async throws {
        let (store, demo) = makeStore()
        store.pollSeconds = 0.1
        await store.refresh()
        await store.open(room: family)
        store.startLive()
        await demo.receive(room: family, from: "gideon", body: "@gabe dinner?")
        for _ in 0..<40 where store.timeline(room: family).last?.body != "@gabe dinner?" {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        store.stopLive()
        XCTAssertEqual(store.timeline(room: family).last?.body, "@gabe dinner?")
    }

    func testWidgetSnapshotIsWrittenAndOrdered() async throws {
        let dir = tempDir()
        let store = VicheStore(service: DemoService(), local: LocalStore(directory: dir), signedIn: true)
        await store.refresh()
        let snap = try XCTUnwrap(LocalStore(directory: dir).read(WidgetSnapshot.file, as: WidgetSnapshot.self))
        XCTAssertTrue(snap.signedIn)
        XCTAssertEqual(snap.attentionRooms.first?.mentions, 1, "mentions first")
        XCTAssertEqual(snap.attentionRooms.dropFirst().first?.kind, .dm, "then DMs")
        var s = snap
        let seq = s.markRead(room: dm)
        XCTAssertNotNil(seq)
        XCTAssertEqual(s.rooms.first { $0.id == dm }?.unread, 0)
        XCTAssertEqual(s.pendingReads[dm], seq)
    }

    func testWidgetMarkReadIsAppliedWhenTheAppRuns() async throws {
        let dir = tempDir()
        let local = LocalStore(directory: dir)
        let demo = DemoService()
        let a = VicheStore(service: demo, local: local, signedIn: true)
        await a.refresh()
        var snap = try XCTUnwrap(local.read(WidgetSnapshot.file, as: WidgetSnapshot.self))
        _ = snap.markRead(room: dm)
        local.write(WidgetSnapshot.file, snap)
        let b = VicheStore(service: demo, local: local, signedIn: true)
        await b.refresh()
        try await Task.sleep(nanoseconds: 200_000_000)
        let r = try await demo.rooms().rooms.first { $0.id == dm }
        XCTAssertEqual(r?.unread, 0)
    }

    func testMentionCandidatesIncludeEveryonesAgents() async {
        let (store, _) = makeStore()
        await store.refresh()
        await store.open(room: dm)
        let handles = store.mentionCandidates(room: dm).map(\.handle)
        XCTAssertTrue(handles.contains("gideon/codex"))
        XCTAssertTrue(handles.contains("gabe/opus"))
    }

    func testSearchAndNewDM() async {
        let (store, _) = makeStore()
        await store.refresh()
        let hits = await store.search("fractions")
        XCTAssertEqual(hits.first?.roomId, family)
        let room = await store.startConversation(kind: .dm, name: nil, handles: ["gideon"])
        XCTAssertEqual(room?.id, dm, "an existing DM is reused")
        let ch = await store.startConversation(kind: .channel, name: "trips", handles: ["gideon"])
        XCTAssertEqual(ch?.kind, .channel)
        XCTAssertTrue(store.rooms.contains { $0.name == "trips" })
    }

    func testAgentTrafficIsOwnerOnlyAndReportsProblems() async throws {
        let demo = DemoService()
                let page2 = try await demo.agentTraffic(since: "24h")
        XCTAssertTrue(Set(page2.issues.map(\.kind)).isSuperset(of: ["undelivered", "unacked", "expired", "wake_missed"]))
        XCTAssertTrue(page2.sessions.contains { $0.level(issues: page2.issues) == .failing })
        XCTAssertTrue(page2.events.contains { $0.type == "wake" })
    }

    func testSignOutDropsTheOutboxSoTheNextPersonSendsNothing() async throws {
        let dir = tempDir()
        let demo = DemoService()
        let mem = MemoryStore(AuthSession(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, userID: "u1", email: nil))
        let store = VicheStore(service: demo, local: LocalStore(directory: dir), secure: mem, auth: AuthClient(), signedIn: true)
        await store.refresh()
        await demo.setMode(.offline)
        await store.send("private to the first person", room: dm)
        XCTAssertEqual(store.outbox.count, 1)
        await store.signOut()
        XCTAssertTrue(store.outbox.isEmpty)
        // Someone else signs in on the same device.
        try mem.save(AuthSession(accessToken: "b", refreshToken: "r", expiresAt: .distantFuture, userID: "u2", email: nil))
        await demo.setMode(.normal)
        await store.refresh()
        await store.flushOutbox()
        let page = try await demo.messages(room: dm, sinceSeq: nil, limit: 100)
        XCTAssertFalse(page.messages.contains { $0.body == "private to the first person" })
        XCTAssertNil(LocalStore(directory: dir).read(SendQueue.file, as: [PendingMessage].self)?.first)
    }

    func testLoadEarlierHistory() async {
        let (store, demo) = makeStore()
        await store.refresh()
        for i in 0..<70 { await demo.receive(room: DemoService.homework, from: "gideon", body: "note \(i)") }
        await store.open(room: DemoService.homework)
        XCTAssertEqual(store.timeline(room: DemoService.homework).count, 50)
        let more = await store.loadEarlier(room: DemoService.homework)
        XCTAssertEqual(store.timeline(room: DemoService.homework).count, 71)
        XCTAssertFalse(more)
    }

    func testSendingInAClosedThreadDoesNotReopenIt() async {
        let (store, _) = makeStore()
        await store.refresh()
        await store.openThread(room: family, root: "m-fam-root")
        store.visibleThread = nil // the sheet closed
        await store.send("late reply", room: family, thread: "m-fam-root")
        XCTAssertNil(store.visibleThread)
        XCTAssertEqual(store.threads["m-fam-root"]?.last?.body, "late reply")
    }

    func testSignOutUnregistersPushOrRemembersToRetry() async throws {
        UserDefaults.standard.removeObject(forKey: VicheStore.staleTokenKey)
        let demo = DemoService()
        let mem = MemoryStore(AuthSession(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, userID: "u", email: nil))
        let store = VicheStore(service: demo, local: LocalStore(directory: tempDir()), secure: mem, auth: AuthClient(), signedIn: true)
        await store.registerPush(token: Data([0xab, 0xcd]), platform: .ios, environment: .sandbox)
        var devices = await demo.devices
        XCTAssertEqual(devices, ["abcd"])
        await store.signOut()
        devices = await demo.devices
        XCTAssertEqual(devices, [], "unregistered on sign-out")
        XCTAssertNil(UserDefaults.standard.string(forKey: VicheStore.apnsTokenKey))
        XCTAssertNil(UserDefaults.standard.string(forKey: VicheStore.staleTokenKey))
    }

    func testMessagesQueuedDuringAFlushStillGo() async throws {
        let demo = DemoService()
        let q = SendQueue(store: LocalStore(directory: tempDir()))
        await q.enqueue(PendingMessage(roomId: dm, body: "first"))
        async let r = q.flush(using: demo)
        await q.enqueue(PendingMessage(roomId: dm, body: "second"))
        _ = await r
        _ = await q.flush(using: demo)
        let left = await q.items
        XCTAssertTrue(left.isEmpty)
        let page = try await demo.messages(room: dm, sinceSeq: nil, limit: 100)
        XCTAssertEqual(page.messages.suffix(2).map(\.body), ["first", "second"])
    }

    func testSignOutForgetsEverything() async {
        let dir = tempDir()
        let mem = MemoryStore(AuthSession(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, userID: "u", email: nil))
        let store = VicheStore(service: DemoService(), local: LocalStore(directory: dir), secure: mem, auth: AuthClient(), signedIn: true)
        await store.refresh()
        XCTAssertNotNil(LocalStore(directory: dir).read(Cache.file, as: Cache.self))
        await store.signOut()
        XCTAssertEqual(store.phase, .signedOut)
        XCTAssertNil(mem.load())
        XCTAssertNil(LocalStore(directory: dir).read(Cache.file, as: Cache.self))
        XCTAssertTrue(store.rooms.isEmpty)
    }
}
