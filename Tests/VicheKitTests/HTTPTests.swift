import XCTest
@testable import VicheKit

/// Answers requests from a script, and records them.
final class StubProtocol: URLProtocol {
    struct Reply { var status: Int; var body: String; var headers: [String: String] = [:] }
    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [Data] = []
    static let lock = NSLock()

    static func reset(_ r: [Reply]) { lock.lock(); replies = r; requests = []; bodies = []; lock.unlock() }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.requests.append(request)
        var body = request.httpBody ?? Data()
        if body.isEmpty, let s = request.httpBodyStream {
            s.open(); var buf = [UInt8](repeating: 0, count: 65536)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; body.append(buf, count: n) }
            s.close()
        }
        Self.bodies.append(body)
        let r = Self.replies.isEmpty ? Reply(status: 500, body: "{}") : Self.replies.removeFirst()
        Self.lock.unlock()
        let resp = HTTPURLResponse(url: request.url!, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: r.headers)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(r.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class HTTPServiceTests: XCTestCase {
    var session: URLSession!

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        session = URLSession(configuration: c)
    }

    func service(_ s: AuthSession = AuthSession(accessToken: "tok-1", refreshToken: "ref-1", expiresAt: Date().addingTimeInterval(3600), userID: "u", email: nil)) -> (HTTPService, MemoryStore) {
        let store = MemoryStore(s)
        let auth = AuthClient(baseURL: URL(string: "https://example.test")!, apiKey: "pk", urlSession: session)
        return (HTTPService(base: URL(string: "https://example.test/api")!, pushBase: URL(string: "https://example.test/functions/v1/viche-push")!,
                            tokens: TokenProvider(store: store, auth: auth), urlSession: session,
                            installID: { "test-install-secret-0123456789-abcdef" }), store)
    }

    func testPostsAsThePersonWithTheSessionCookie() async throws {
        StubProtocol.reset([.init(status: 201, body: #"{"sent":true,"id":"m1","seq":9,"as":"ana","kind":"person","hop":0,"mentions":["leo"],"at":"2026-12-27T10:00:00Z"}"#)])
        let (svc, _) = service()
        let r = try await svc.send(room: "r1", body: "hi @leo", clientMsgID: "c1", threadRoot: "t1", alsoToChannel: true)
        XCTAssertEqual(r.seq, 9)
        let req = StubProtocol.requests[0]
        XCTAssertEqual(req.url?.path, "/api/rooms/r1/messages")
        XCTAssertEqual(req.httpMethod, "POST")
        // A browser session posts as the person; a bearer token would post as an agent.
        XCTAssertEqual(req.value(forHTTPHeaderField: "Cookie"), "sb-access-token=tok-1")
        XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "application/json", "the CSRF rule")
        let json = try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as! [String: Any]
        XCTAssertEqual(json["client_msg_id"] as? String, "c1")
        XCTAssertEqual(json["thread_root"] as? String, "t1")
        XCTAssertEqual(json["also_in_channel"] as? Bool, true)
    }

    func testChangesWithoutABodyStillSendJSON() async throws {
        StubProtocol.reset([.init(status: 200, body: #"{"pinned":true}"#)])
        let (svc, _) = service()
        try await svc.pin(room: "r", message: "m", on: true)
        XCTAssertEqual(StubProtocol.requests[0].url?.path, "/api/rooms/r/messages/m/pin")
        XCTAssertEqual(StubProtocol.requests[0].value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(String(data: StubProtocol.bodies[0], encoding: .utf8), "{}")
    }

    func testReadsAndNotifyLevelsUseTheSharedPlaces() async throws {
        StubProtocol.reset([.init(status: 200, body: #"{"reads":{"r":9}}"#), .init(status: 200, body: #"{"default":"all","rooms":{"r":"mentions"}}"#)])
        let (svc, _) = service()
        try await svc.markRead(room: "r", seq: 9)
        try await svc.setNotify(room: "r", level: .mentions)
        XCTAssertEqual(StubProtocol.requests[0].httpMethod, "PUT")
        XCTAssertEqual(StubProtocol.requests[0].url?.path, "/api/rooms/reads")
        let reads = try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as! [String: Any]
        XCTAssertEqual((reads["reads"] as? [String: Int])?["r"], 9)
        XCTAssertEqual(StubProtocol.requests[1].httpMethod, "PATCH")
        XCTAssertEqual(StubProtocol.requests[1].url?.path, "/api/rooms/push")
        let push = try JSONSerialization.jsonObject(with: StubProtocol.bodies[1]) as! [String: Any]
        XCTAssertEqual((push["rooms"] as? [String: String])?["r"], "mentions")
    }

    func testOlderHistoryAndRoomCreationShapes() async throws {
        StubProtocol.reset([
            .init(status: 200, body: #"{"room":"r","messages":[],"next_since":0}"#),
            .init(status: 201, body: #"{"created":true,"room_id":"n1","kind":"channel"}"#),
            .init(status: 201, body: #"{"created":true,"room_id":"n2","kind":"channel"}"#),
        ])
        let (svc, _) = service()
        _ = try await svc.messages(room: "r", beforeSeq: 40, limit: 50)
        XCTAssertTrue(StubProtocol.requests[0].url!.query!.contains("before=40"))
        _ = try await svc.createRoom(kind: .channel, name: "trips", members: [], isPrivate: true, handle: "ana", level: 34)
        let a = try JSONSerialization.jsonObject(with: StubProtocol.bodies[1]) as! [String: Any]
        XCTAssertEqual(a["visibility"] as? String, "private")
        _ = try await svc.createRoom(kind: .channel, name: "trips", members: [], isPrivate: false, handle: "ana", level: 32)
        let b = try JSONSerialization.jsonObject(with: StubProtocol.bodies[2]) as! [String: Any]
        XCTAssertEqual(b["handle"] as? String, "ana", "a 032 server takes { name, handle }")
        XCTAssertNil(b["kind"])
    }

    func testCardTapBody() async throws {
        StubProtocol.reset([.init(status: 201, body: #"{"tapped":true,"seq":1,"action_id":"todo:push","value":"done","by":"ana"}"#)])
        let (svc, _) = service()
        try await svc.cardAction(room: "r", message: "m", action: .tick(checklist: "todo", item: "push", done: true))
        XCTAssertEqual(StubProtocol.requests[0].url?.path, "/api/rooms/r/cards/m/actions")
        let json = try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as! [String: Any]
        XCTAssertEqual(json["action_id"] as? String, "todo:push")
        XCTAssertEqual(json["value"] as? String, "done")
    }

    func testRefreshesOnceOn401() async throws {
        StubProtocol.reset([
            .init(status: 401, body: #"{"error":{"code":"unauthorized","message":"x"}}"#),
            .init(status: 200, body: #"{"access_token":"tok-2","refresh_token":"ref-2","expires_in":3600,"user":{"id":"u"}}"#),
            .init(status: 200, body: #"{"rooms":[]}"#),
        ])
        let (svc, store) = service()
        let rooms = try await svc.rooms()
        XCTAssertEqual(rooms.rooms.count, 0)
        XCTAssertEqual(store.load()?.accessToken, "tok-2")
        XCTAssertEqual(StubProtocol.requests[1].url?.path, "/auth/v1/token")
        XCTAssertEqual(StubProtocol.requests[2].value(forHTTPHeaderField: "Cookie"), "sb-access-token=tok-2")
    }

    func testExpiredTokenIsRefreshedFirst() async throws {
        StubProtocol.reset([
            .init(status: 200, body: #"{"access_token":"tok-3","refresh_token":"ref-3","expires_in":3600,"user":{"id":"u"}}"#),
            .init(status: 200, body: #"{"rooms":[],"me":{"handle":"ana","via":"cookie"},"level":34}"#),
        ])
        let (svc, _) = service(AuthSession(accessToken: "old", refreshToken: "r", expiresAt: Date().addingTimeInterval(-5), userID: "u", email: nil))
        let page = try await svc.rooms()
        XCTAssertEqual(page.me.handle, "ana")
        XCTAssertEqual(StubProtocol.requests.last?.value(forHTTPHeaderField: "Cookie"), "sb-access-token=tok-3")
    }

    func testRoomsDisabledIsTheSetUpState() async {
        StubProtocol.reset([.init(status: 503, body: #"{"error":"rooms_disabled","message":"off"}"#)])
        let (svc, _) = service()
        do { _ = try await svc.rooms(); XCTFail() } catch let e as VicheError { XCTAssertEqual(e, .settingUp(code: "rooms_disabled")) } catch { XCTFail() }
    }

    func testDevicesGoToThePushFunctionWithABearer() async throws {
        StubProtocol.reset([.init(status: 200, body: #"{"registered":true}"#)])
        let (svc, _) = service()
        try await svc.registerDevice(token: "abcd", platform: .ios, environment: .sandbox)
        XCTAssertEqual(StubProtocol.requests[0].url?.path, "/functions/v1/viche-push/devices")
        XCTAssertEqual(StubProtocol.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer tok-1")
        let json = try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as! [String: Any]
        XCTAssertEqual(json["bundle_id"] as? String, "ai.my2b.viche")
        XCTAssertEqual(json["platform"] as? String, "ios")
        XCTAssertEqual(json["install_id"] as? String, "test-install-secret-0123456789-abcdef", "binds the device to this install")
    }

    func testNoInstallSecretMeansNoRegistrationYet() async {
        StubProtocol.reset([])
        let store = MemoryStore(AuthSession(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, userID: "u", email: nil))
        let svc = HTTPService(base: URL(string: "https://example.test/api")!, pushBase: URL(string: "https://example.test/functions/v1/viche-push")!,
                              tokens: TokenProvider(store: store, auth: AuthClient()), urlSession: session, installID: { nil })
        do { try await svc.registerDevice(token: "ab", platform: .ios, environment: .sandbox); XCTFail() } catch {}
        XCTAssertTrue(StubProtocol.requests.isEmpty, "never sends a throwaway secret")
    }

    func testTheWidgetNeverSpendsTheRefreshToken() async {
        StubProtocol.reset([.init(status: 401, body: #"{"error":{"code":"unauthorized"}}"#)])
        let store = MemoryStore(AuthSession(accessToken: "tok", refreshToken: "ref", expiresAt: Date().addingTimeInterval(3600), userID: "u", email: nil))
        let auth = AuthClient(baseURL: URL(string: "https://example.test")!, apiKey: "pk", urlSession: session)
        let svc = HTTPService(base: URL(string: "https://example.test/api")!, tokens: TokenProvider(store: store, auth: auth, mayRefresh: false), urlSession: session)
        do { try await svc.markRead(room: "r", seq: 1); XCTFail() } catch {}
        XCTAssertFalse(StubProtocol.requests.contains { $0.url?.path == "/auth/v1/token" }, "no refresh from the widget")
        XCTAssertEqual(store.load()?.refreshToken, "ref")
    }

    func testA401FromThePushFunctionDoesNotEndTheSession() async throws {
        StubProtocol.reset([
            .init(status: 401, body: #"{"error":{"code":"unauthorized"}}"#),
            .init(status: 200, body: #"{"access_token":"tok-2","refresh_token":"ref-2","expires_in":3600,"user":{"id":"u"}}"#),
            .init(status: 401, body: #"{"error":{"code":"unauthorized"}}"#),
        ])
        let (svc, store) = service()
        do { try await svc.registerDevice(token: "ab", platform: .ios, environment: .sandbox); XCTFail() } catch let e as VicheError {
            XCTAssertEqual(e, .server(status: 401, code: "push_unauthorized"))
        }
        XCTAssertNotNil(store.load(), "still signed in")
        XCTAssertFalse(StubProtocol.requests.contains { $0.url?.path == "/auth/v1/token" }, "a push 401 doesn't spend the refresh token")
    }

    func testPathPartsAreEscaped() async throws {
        StubProtocol.reset([.init(status: 200, body: "{}")])
        let (svc, _) = service()
        try await svc.removeMember(room: "r", handle: "gidéon")
        XCTAssertEqual(StubProtocol.requests[0].httpMethod, "DELETE")
        XCTAssertTrue(StubProtocol.requests[0].url!.absoluteString.hasSuffix("/api/rooms/r/members/gid%C3%A9on"), StubProtocol.requests[0].url!.absoluteString)
    }

    func testIdsCannotWalkThePath() async throws {
        StubProtocol.reset([.init(status: 200, body: #"{"messages":[]}"#)])
        let (svc, _) = service()
        _ = try await svc.pins(room: "../../admin/a/b?c#d")
        let s = StubProtocol.requests[0].url!.absoluteString
        XCTAssertTrue(s.hasPrefix("https://example.test/api/rooms/"), s)
        XCTAssertFalse(s.contains("?"), s)
        XCTAssertTrue(s.contains("a%2Fb%3Fc%23d/pins"), s)
    }

    func testSignOutIsThisDeviceOnly() async {
        StubProtocol.reset([.init(status: 204, body: "")])
        let auth = AuthClient(baseURL: URL(string: "https://example.test")!, apiKey: "pk", urlSession: session)
        await auth.signOut(AuthSession(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, userID: "u", email: nil))
        XCTAssertEqual(StubProtocol.requests[0].url?.query, "scope=local", "never every browser and device")
    }

    func testSignInWrongPasswordIsUnauthorized() async {
        StubProtocol.reset([.init(status: 400, body: #"{"error":"invalid_grant"}"#)])
        let auth = AuthClient(baseURL: URL(string: "https://example.test")!, apiKey: "pk", urlSession: session)
        do { _ = try await auth.signIn(email: "a@b.c", password: "nope"); XCTFail() } catch let e as VicheError { XCTAssertEqual(e, .unauthorized) } catch { XCTFail() }
        XCTAssertEqual(StubProtocol.requests[0].value(forHTTPHeaderField: "apikey"), "pk")
    }

    func testNetworkFailureIsOffline() async {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1
        let dead = URLSession(configuration: c)
        let store = MemoryStore(AuthSession(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, userID: "u", email: nil))
        let svc = HTTPService(base: URL(string: "https://127.0.0.1:1/x")!, tokens: TokenProvider(store: store, auth: AuthClient()), urlSession: dead)
        do { _ = try await svc.rooms(); XCTFail() } catch let e as VicheError { XCTAssertEqual(e, .offline) } catch { XCTFail("\(error)") }
    }
}
