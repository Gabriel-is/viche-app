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
        // Postgres "2026-12-27 10:00:00.123+00"
        let p = DateFormatter()
        p.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ss.SSSXXXXX", "yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ss.SSSSSSx", "yyyy-MM-dd HH:mm:ssx"] {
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

/// The live server: the cloud-mcp `viche` edge function (docs/api.md).
/// The access token goes in the Authorization header and nowhere else.
public final class HTTPService: VicheService, @unchecked Sendable {
    let base: URL
    let pushBase: URL
    let tokens: TokenProvider
    let urlSession: URLSession

    public init(base: URL = VicheConfig.apiBase, pushBase: URL = VicheConfig.pushBase, tokens: TokenProvider, urlSession: URLSession = .shared) {
        self.base = base; self.pushBase = pushBase; self.tokens = tokens; self.urlSession = urlSession
    }

    struct Empty: Codable {}

    func request<T: Decodable>(_ method: String, _ path: String, query: [String: String?] = [:], body: Encodable? = nil,
                               base override: URL? = nil, timeout: TimeInterval = 20, as: T.Type = T.self) async throws -> T {
        // `path` is already percent-escaped part by part (see path(_:)).
        var comps = URLComponents(url: override ?? base, resolvingAgainstBaseURL: false)!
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
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(VicheConfig.publishableKey, forHTTPHeaderField: "apikey")
            let token = try await tokens.current(forceRefresh: attempt > 1)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try VicheJSON.encoder().encode(AnyEncodable(body))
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
            if err == .unauthorized && attempt == 1 { continue } // refresh the token once
            // The push function is deployed separately: its 401 must not end the session.
            if err == .unauthorized && override == pushBase { throw VicheError.server(status: 401, code: "push_unauthorized") }
            throw err
        }
    }

    func path(_ parts: String...) -> String {
        // Each part is one path segment: "/", "?", "#" and "%" are escaped, so an id can't walk the path.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return parts.map { $0 == ".." || $0 == "." ? "%2E%2E" : ($0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }
            .joined(separator: "/")
    }

    struct RoomsBody: Decodable { var rooms: [Room] }
    struct MessagesBody: Decodable { var messages: [Message] }
    struct HitsBody: Decodable { var hits: [SearchHit] }
    struct DirectoryBody: Decodable { var people: [Participant]?; var agents: [Participant]? }
    struct PolicyBody: Decodable { var policies: [AgentPolicy] }
    struct InvitesBody: Decodable { var invites: [Invite] }
    struct TokensBody: Decodable { var tokens: [AccessToken] }
    struct AuditBody: Decodable { var events: [AuditEntry] }

    public func me() async throws -> Profile { try await request("GET", "me") }

    public func rooms() async throws -> [Room] {
        try await request("GET", "rooms", as: RoomsBody.self).rooms
    }

    public func messages(room: String, sinceSeq: Int?, limit: Int) async throws -> MessagePage {
        var page = try await request("GET", path("rooms", room, "messages"),
                                     query: ["since_seq": sinceSeq.map(String.init), "limit": String(limit)], as: MessagePage.self)
        for i in page.messages.indices where page.messages[i].roomId.isEmpty { page.messages[i].roomId = room }
        return page
    }

    public func thread(room: String, root: String) async throws -> [Message] {
        try await request("GET", path("rooms", room, "threads", root), as: MessagesBody.self).messages
            .map { var m = $0; if m.roomId.isEmpty { m.roomId = room }; return m }
    }

    struct SendBody: Encodable { var body: String; var clientMsgId: String; var threadRoot: String?; var alsoSendToChannel: Bool? }

    public func send(room: String, body: String, clientMsgID: String, threadRoot: String?, alsoToChannel: Bool) async throws -> SendResult {
        try await request("POST", path("rooms", room, "messages"),
                          body: SendBody(body: body, clientMsgId: clientMsgID, threadRoot: threadRoot,
                                         alsoSendToChannel: threadRoot == nil ? nil : alsoToChannel))
    }

    public func edit(room: String, message: String, body: String) async throws {
        _ = try await request("PATCH", path("rooms", room, "messages", message), body: ["body": body], as: Empty.self)
    }

    public func delete(room: String, message: String) async throws {
        _ = try await request("DELETE", path("rooms", room, "messages", message), as: Empty.self)
    }

    public func react(room: String, message: String, emoji: String, on: Bool) async throws {
        _ = try await request(on ? "PUT" : "DELETE", path("rooms", room, "messages", message, "reactions", emoji), as: Empty.self)
    }

    public func pin(room: String, message: String, on: Bool) async throws {
        _ = try await request(on ? "PUT" : "DELETE", path("rooms", room, "messages", message, "pin"), as: Empty.self)
    }

    public func pins(room: String) async throws -> [Message] {
        try await request("GET", path("rooms", room, "pins"), as: MessagesBody.self).messages
    }

    public func members(room: String) async throws -> Members {
        try await request("GET", path("rooms", room, "members"))
    }

    public func directory() async throws -> [Participant] {
        let d = try await request("GET", "directory", as: DirectoryBody.self)
        return (d.people ?? []).map { var p = $0; p.kind = .person; return p } + (d.agents ?? []).map { var p = $0; p.kind = .agent; return p }
    }

    struct CreateBody: Encodable { var kind: RoomKind; var name: String?; var handles: [String] }
    struct CreatedBody: Decodable { var room: Room }

    public func createConversation(kind: RoomKind, name: String?, handles: [String]) async throws -> Room {
        try await request("POST", "rooms", body: CreateBody(kind: kind, name: name, handles: handles), as: CreatedBody.self).room
    }

    public func markRead(room: String, seq: Int) async throws {
        _ = try await request("POST", path("rooms", room, "read"), body: ["seq": seq], as: Empty.self)
    }

    public func setMuted(room: String, muted: Bool) async throws {
        // Served by viche-push (cloud-mcp PR #87, table room_push_prefs) until the person API has it.
        _ = try await request("PUT", path("rooms", room, "mute"), body: ["muted": muted], base: pushBase, as: Empty.self)
    }

    public func setAgentsMayAnswer(room: String, on: Bool) async throws {
        _ = try await request("PATCH", path("rooms", room, "settings"), body: ["agents_may_answer": on], as: Empty.self)
    }

    public func search(query: String, room: String?) async throws -> [SearchHit] {
        try await request("GET", "search", query: ["q": query, "room": room], as: HitsBody.self).hits
    }

    public func wait(cursor: String?, timeoutSeconds: Int) async throws -> WaitResult {
        try await request("GET", "wait", query: ["cursor": cursor, "timeout_seconds": String(timeoutSeconds)],
                          timeout: TimeInterval(timeoutSeconds + 15))
    }

    struct DeviceBody: Encodable { var token: String; var platform: Platform; var environment: PushEnvironment; var bundleId: String }

    public func registerDevice(token: String, platform: Platform, environment: PushEnvironment) async throws {
        _ = try await request("POST", "devices", body: DeviceBody(token: token, platform: platform, environment: environment, bundleId: VicheConfig.bundleID),
                              base: pushBase, as: Empty.self)
    }

    public func unregisterDevice(token: String) async throws {
        _ = try await request("DELETE", path("devices", token), base: pushBase, as: Empty.self)
    }

    public func agentTraffic(cursor: String?) async throws -> TrafficPage {
        try await request("GET", "traffic", query: ["cursor": cursor])
    }

    public func cardAction(room: String, message: String, action: CardAction) async throws {
        _ = try await request("POST", path("rooms", room, "messages", message, "card-action"), body: action, as: Empty.self)
    }

    public func setRole(room: String, handle: String, role: Role) async throws {
        _ = try await request("PATCH", path("rooms", room, "members", handle), body: ["role": role.rawValue], as: Empty.self)
    }

    public func removeMember(room: String, handle: String) async throws {
        _ = try await request("DELETE", path("rooms", room, "members", handle), as: Empty.self)
    }

    public func agentPolicy(room: String) async throws -> [AgentPolicy] {
        try await request("GET", path("rooms", room, "agent-policy"), as: PolicyBody.self).policies
    }

    public func setAgentPolicy(room: String, policy: AgentPolicy) async throws {
        _ = try await request("PUT", path("rooms", room, "agent-policy", policy.personHandle), body: policy, as: Empty.self)
    }

    public func invites(room: String) async throws -> [Invite] {
        try await request("GET", path("rooms", room, "invites"), as: InvitesBody.self).invites
    }

    struct InviteBody: Encodable { var role: Role; var expiresDays: Int }

    public func createInvite(room: String, role: Role, expiresDays: Int) async throws -> CreatedInvite {
        try await request("POST", path("rooms", room, "invites"), body: InviteBody(role: role, expiresDays: expiresDays))
    }

    public func revokeInvite(room: String, invite: String) async throws {
        _ = try await request("DELETE", path("rooms", room, "invites", invite), as: Empty.self)
    }

    public func tokens() async throws -> [AccessToken] {
        try await request("GET", "tokens", as: TokensBody.self).tokens
    }

    public func revokeToken(id: String) async throws {
        _ = try await request("DELETE", path("tokens", id), as: Empty.self)
    }

    public func audit(room: String) async throws -> [AuditEntry] {
        try await request("GET", path("rooms", room, "audit"), as: AuditBody.self).events
    }
}

struct AnyEncodable: Encodable {
    let value: Encodable
    init(_ v: Encodable) { value = v }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
