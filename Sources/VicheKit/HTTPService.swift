import Foundation

public enum VicheJSON {
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let date = parseDate(s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "bad date"))
        }
        return d
    }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(formatDate(date))
        }
        return e
    }

    public static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        // Postgres: "2026-12-27T10:00:00.123456+00:00" or "2026-12-27 10:00:00.123+00"
        let p = DateFormatter()
        p.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ss.SSSXXXXX",
                    "yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ss.SSSSSSx", "yyyy-MM-dd HH:mm:ssx"] {
            p.dateFormat = fmt
            if let d = p.date(from: s) { return d }
        }
        return nil
    }

    public static func formatDate(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }
}

/// The live server: my2b.ai's Viche API (specs/viche-api.md), the same one
/// the web app uses.
///
/// Who speaks: the contract says a browser session posts as the person and
/// any bearer token posts as an agent. This app is the person, so it sends
/// the person's login the way the browser does, as the `sb-access-token`
/// cookie (the same Supabase access token), and every change carries
/// `Content-Type: application/json` (the CSRF rule). The login comes from
/// the Keychain, goes in that one header, and is never logged.
public final class HTTPService: VicheService, @unchecked Sendable {
    let base: URL
    let pushBase: URL
    let tokens: TokenProvider
    let urlSession: URLSession
    let installID: @Sendable () -> String?

    public init(base: URL = VicheConfig.apiBase, pushBase: URL = VicheConfig.pushBase, tokens: TokenProvider, urlSession: URLSession = .shared,
                installID: @escaping @Sendable () -> String? = { InstallIdentity.current() }) {
        self.base = base; self.pushBase = pushBase; self.tokens = tokens; self.urlSession = urlSession; self.installID = installID
    }

    struct Empty: Codable {}

    func request<T: Decodable>(_ method: String, _ path: String, query: [String: String?] = [:], body: Encodable? = nil,
                               push: Bool = false, timeout: TimeInterval = 20, as: T.Type = T.self) async throws -> T {
        let root = push ? pushBase : base
        // `path` is already percent-escaped part by part (see path(_:)).
        var comps = URLComponents(url: root, resolvingAgainstBaseURL: false)!
        comps.percentEncodedPath = comps.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty
            ? "/" + path : comps.percentEncodedPath + "/" + path
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }.sorted { $0.name < $1.name }
        if !items.isEmpty { comps.queryItems = items }
        var attempt = 0
        while true {
            attempt += 1
            var req = URLRequest(url: comps.url!)
            req.httpMethod = method
            req.timeoutInterval = timeout
            req.httpShouldHandleCookies = false
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let token = try await tokens.current(forceRefresh: attempt > 1)
            if push {
                req.setValue(VicheConfig.publishableKey, forHTTPHeaderField: "apikey")
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            } else {
                req.setValue("sb-access-token=\(token)", forHTTPHeaderField: "Cookie")
            }
            if method != "GET" {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try body.map { try VicheJSON.encoder().encode(AnyEncodable($0)) } ?? Data("{}".utf8)
            }
            let data: Data, resp: URLResponse
            do { (data, resp) = try await urlSession.data(for: req) } catch {
                if (error as? URLError)?.code == .cancelled { throw CancellationError() }
                throw VicheError.offline
            }
            let http = resp as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if (200..<300).contains(status) {
                if T.self == Empty.self { return Empty() as! T }
                do { return try VicheJSON.decoder().decode(T.self, from: data) } catch { throw VicheError.decoding }
            }
            let err = VicheError.from(status: status, data: data, retryAfterHeader: http?.value(forHTTPHeaderField: "Retry-After"))
            if err == .unauthorized && attempt == 1 && !push { continue } // refresh the login once (not for the push function)
            // The push function is deployed separately: its 401 must not end the session.
            if err == .unauthorized && push { throw VicheError.server(status: 401, code: "push_unauthorized") }
            throw err
        }
    }

    func path(_ parts: String...) -> String {
        // Each part is one path segment: "/", "?", "#" and "%" are escaped, so an id can't walk the path.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return parts.map { $0 == ".." || $0 == "." ? "%2E%2E" : ($0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }
            .joined(separator: "/")
    }

    struct MessagesBody: Decodable { var messages: Lossy<Message> }
    struct HitsBody: Decodable { var hits: Lossy<SearchHit> }
    struct TokensBody: Decodable { var tokens: Lossy<AccessToken> }
    struct ReadsBody: Codable { var reads: [String: Int] }
    struct Created: Decodable { var roomId: String }

    public func rooms() async throws -> RoomsPage { try await request("GET", "rooms") }

    public func messages(room: String, sinceSeq: Int?, limit: Int) async throws -> MessagePage {
        var page = try await request("GET", path("rooms", room, "messages"),
                                     query: ["since": sinceSeq.map(String.init), "limit": String(min(max(limit, 1), 100))], as: MessagePage.self)
        for i in page.messages.indices { page.messages[i].roomId = room }
        return page
    }

    public func messages(room: String, beforeSeq: Int, limit: Int) async throws -> MessagePage {
        var page = try await request("GET", path("rooms", room, "messages"),
                                     query: ["before": String(beforeSeq), "limit": String(min(max(limit, 1), 100))], as: MessagePage.self)
        for i in page.messages.indices { page.messages[i].roomId = room }
        return page
    }

    public func thread(room: String, root: String) async throws -> [Message] {
        try await request("GET", path("rooms", room, "messages"), query: ["thread": root, "limit": "100"], as: MessagesBody.self)
            .messages.items.map { var m = $0; m.roomId = room; return m }
    }

    struct SendBody: Encodable { var body: String; var clientMsgId: String; var threadRoot: String?; var alsoInChannel: Bool? }

    public func send(room: String, body: String, clientMsgID: String, threadRoot: String?, alsoToChannel: Bool) async throws -> SendResult {
        try await request("POST", path("rooms", room, "messages"),
                          body: SendBody(body: body, clientMsgId: clientMsgID, threadRoot: threadRoot,
                                         alsoInChannel: threadRoot == nil ? nil : alsoToChannel))
    }

    public func edit(room: String, message: String, body: String) async throws {
        _ = try await request("PATCH", path("rooms", room, "messages", message), body: ["body": body], as: Empty.self)
    }

    public func delete(room: String, message: String) async throws {
        _ = try await request("DELETE", path("rooms", room, "messages", message), as: Empty.self)
    }

    public func react(room: String, message: String, emoji: String, on: Bool) async throws {
        _ = try await request(on ? "POST" : "DELETE", path("rooms", room, "messages", message, "reactions"), body: ["emoji": emoji], as: Empty.self)
    }

    public func pin(room: String, message: String, on: Bool) async throws {
        _ = try await request(on ? "POST" : "DELETE", path("rooms", room, "messages", message, "pin"), as: Empty.self)
    }

    public func pins(room: String) async throws -> [Message] {
        try await request("GET", path("rooms", room, "pins"), as: MessagesBody.self).messages.items.map { var m = $0; m.roomId = room; return m }
    }

    public func members(room: String) async throws -> Members {
        try await request("GET", path("rooms", room))
    }

    public func openDM(handle: String) async throws -> String {
        try await request("POST", path("rooms", "dm"), body: ["handle": handle], as: Created.self).roomId
    }

    struct CreateBody: Encodable { var kind: RoomKind; var visibility: String; var name: String?; var members: [String] }
    struct CreateBody32: Encodable { var name: String; var handle: String }

    public func createRoom(kind: RoomKind, name: String?, members: [String], isPrivate: Bool, handle: String, level: Int) async throws -> String {
        if level < 33 {
            // 032: channels only, { name, handle }.
            guard kind == .channel, let name else { throw VicheError.notUpgraded }
            return try await request("POST", "rooms", body: CreateBody32(name: name, handle: handle), as: Created.self).roomId
        }
        let visibility = kind == .channel && !isPrivate ? "public" : "private"
        return try await request("POST", "rooms", body: CreateBody(kind: kind, visibility: visibility, name: name, members: members), as: Created.self).roomId
    }

    public func join(room: String) async throws {
        _ = try await request("POST", path("rooms", room, "join"), as: Empty.self)
    }

    public func reads() async throws -> [String: Int] {
        try await request("GET", path("rooms", "reads"), as: ReadsBody.self).reads
    }

    public func markRead(room: String, seq: Int) async throws {
        _ = try await request("PUT", path("rooms", "reads"), body: ReadsBody(reads: [room: seq]), as: Empty.self)
    }

    public func notifyPrefs() async throws -> NotifyPrefs {
        try await request("GET", path("rooms", "push"))
    }

    public func setNotify(room: String, level: NotifyLevel) async throws {
        _ = try await request("PATCH", path("rooms", "push"), body: ["rooms": [room: level.rawValue]], as: Empty.self)
    }

    public func setAgentsMayAnswer(room: String, on: Bool) async throws {
        _ = try await request("PATCH", path("rooms", room, "settings"), body: ["agents_may_answer": on], as: Empty.self)
    }

    public func search(query: String, room: String?) async throws -> [SearchHit] {
        try await request("GET", path("rooms", "search"), query: ["q": query, "room": room], as: HitsBody.self).hits.items
    }

    struct DeviceBody: Encodable { var token: String; var platform: Platform; var environment: PushEnvironment; var bundleId: String; var installId: String }

    public func registerDevice(token: String, platform: Platform, environment: PushEnvironment) async throws {
        // No install secret yet (Keychain locked): try again on the next launch.
        guard let installID = installID() else { throw VicheError.offline }
        _ = try await request("POST", "devices", body: DeviceBody(token: token, platform: platform, environment: environment, bundleId: VicheConfig.bundleID, installId: installID),
                              push: true, as: Empty.self)
    }

    public func unregisterDevice(token: String) async throws {
        _ = try await request("DELETE", path("devices", token), push: true, as: Empty.self)
    }

    public func agentTraffic(since: String) async throws -> TrafficPage {
        try await request("GET", path("bus", "traffic"), query: ["since": since])
    }

    public func cardAction(room: String, message: String, action: CardAction) async throws {
        _ = try await request("POST", path("rooms", room, "cards", message, "actions"), body: action, as: Empty.self)
    }

    public func settings(room: String) async throws -> RoomSettings {
        try await request("GET", path("rooms", room, "settings"))
    }

    struct PermsBody: Encodable { var perms: AgentPerms }

    public func setPerms(room: String, handle: String, perms: AgentPerms) async throws {
        _ = try await request("PATCH", path("rooms", room, "members", handle, "perms"), body: PermsBody(perms: perms), as: Empty.self)
    }

    public func removeMember(room: String, handle: String) async throws {
        _ = try await request("DELETE", path("rooms", room, "members", handle), as: Empty.self)
    }

    struct InviteBody: Encodable { var role: Role; var expiresDays: Int }

    public func createInvite(room: String, role: Role, expiresDays: Int) async throws -> CreatedInvite {
        try await request("POST", path("rooms", room, "invites"), body: InviteBody(role: role, expiresDays: expiresDays))
    }

    public func revokeInvite(room: String, invite: String) async throws {
        _ = try await request("DELETE", path("rooms", room, "invites", invite), as: Empty.self)
    }

    public func tokens() async throws -> [AccessToken] {
        try await request("GET", path("rooms", "tokens"), as: TokensBody.self).tokens.items
    }

    public func revokeToken(id: String) async throws {
        _ = try await request("DELETE", path("rooms", "tokens", id), as: Empty.self)
    }
}

struct AnyEncodable: Encodable {
    let value: Encodable
    init(_ v: Encodable) { value = v }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
