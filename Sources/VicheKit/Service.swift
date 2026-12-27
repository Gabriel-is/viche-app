import Foundation

public enum VicheConfig {
    /// my2b.ai's Supabase project (2b-core). The publishable key is public by
    /// design (it is what every browser client sends); it grants nothing alone.
    public static let supabaseURL = URL(string: "https://ouvjmcueerqpbofqfhlh.supabase.co")!
    public static let publishableKey = "sb_publishable_RxS5SKEGEadhDif5iki49g_giWNCV2c" // gitleaks:allow (public client key)
    /// The person API (cloud-mcp edge functions). See docs/api.md.
    public static let apiBase = supabaseURL.appendingPathComponent("functions/v1/viche")
    public static let pushBase = supabaseURL.appendingPathComponent("functions/v1/viche-push")
    public static let appGroup = "group.ai.my2b.viche"
    public static let bundleID = "ai.my2b.viche"
    public static let urlScheme = "viche"
}

/// What went wrong, in the terms the app cares about.
public enum VicheError: Error, Equatable, Sendable {
    /// Migrations not applied, or the kill switch is off: "Viche is being set up".
    case settingUp(code: String)
    case unauthorized
    case notFound
    case rateLimited(retryAfter: Int)
    /// The server said no for good (viewer, owner only, too large, secret refused...).
    case refused(code: String, message: String)
    /// No connection / timeout: worth retrying.
    case offline
    case server(status: Int, code: String)
    case decoding

    public var isRetryable: Bool {
        switch self {
        case .offline, .rateLimited, .server: return true
        default: return false
        }
    }

    /// Plain words for the person using the app.
    public var userMessage: String {
        switch self {
        case .settingUp: return "Viche is being set up."
        case .unauthorized: return "Please sign in again."
        case .notFound: return "That conversation is gone, or you're no longer in it."
        case .rateLimited(let s): return "Lots of messages right now. Trying again in \(s)s."
        case .refused(let code, let message):
            switch code {
            case "room_viewer_read_only": return "You can read this conversation but not post in it."
            case "room_owner_only", "owner_only": return "Only the owner can change that."
            case "room_secret_refused": return "That looks like a password or key, so it wasn't sent."
            case "room_body_too_large": return "That message is too long."
            case "room_body_empty": return "The message is empty."
            default: return message.isEmpty ? "That didn't work." : message
            }
        case .offline: return "You're offline. It will send when you're back."
        case .server: return "Something went wrong on the server. It will try again."
        case .decoding: return "The server sent something this version doesn't understand."
        }
    }

    static let setupCodes: Set<String> = ["rooms_not_set_up", "rooms_disabled"]

    /// Maps an HTTP error response to a VicheError.
    public static func from(status: Int, data: Data, retryAfterHeader: String? = nil) -> VicheError {
        struct Body: Decodable { struct E: Decodable { var code: String?; var message: String?; var retryAfter: Int? }; var error: E? }
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        let e = (try? dec.decode(Body.self, from: data))?.error
        let code = e?.code ?? ""
        if setupCodes.contains(code) { return .settingUp(code: code) }
        switch status {
        case 401: return .unauthorized
        case 404: return .notFound
        case 429: return .rateLimited(retryAfter: e?.retryAfter ?? Int(retryAfterHeader ?? "") ?? 30)
        case 400..<500: return .refused(code: code, message: e?.message ?? "")
        default: return .server(status: status, code: code)
        }
    }
}

public enum Platform: String, Codable, Sendable { case ios, macos }
public enum PushEnvironment: String, Codable, Sendable { case sandbox, production }

/// Everything the app asks the server. The live implementation is
/// HTTPService; DemoService is an in-memory stand-in for tests, previews and
/// screenshots (no real data).
public protocol VicheService: Sendable {
    func me() async throws -> Profile
    func rooms() async throws -> [Room]
    func messages(room: String, sinceSeq: Int?, limit: Int) async throws -> MessagePage
    func thread(room: String, root: String) async throws -> [Message]
    func send(room: String, body: String, clientMsgID: String, threadRoot: String?, alsoToChannel: Bool) async throws -> SendResult
    func edit(room: String, message: String, body: String) async throws
    func delete(room: String, message: String) async throws
    func react(room: String, message: String, emoji: String, on: Bool) async throws
    func pin(room: String, message: String, on: Bool) async throws
    func pins(room: String) async throws -> [Message]
    func members(room: String) async throws -> Members
    /// People you share conversations with, and all their agents (anyone's agents can be tagged).
    func directory() async throws -> [Participant]
    func createConversation(kind: RoomKind, name: String?, handles: [String]) async throws -> Room
    func markRead(room: String, seq: Int) async throws
    func setMuted(room: String, muted: Bool) async throws
    func setAgentsMayAnswer(room: String, on: Bool) async throws
    func search(query: String, room: String?) async throws -> [SearchHit]
    func wait(cursor: String?, timeoutSeconds: Int) async throws -> WaitResult
    func registerDevice(token: String, platform: Platform, environment: PushEnvironment) async throws
    func unregisterDevice(token: String) async throws
    /// Owner only, read only: Gabe's own agents' bus traffic.
    func agentTraffic(cursor: String?) async throws -> TrafficPage

    // Cards: a tap on a card's button, poll option or checklist item goes
    // back to the agent that posted it, as a room event.
    func cardAction(room: String, message: String, action: CardAction) async throws

    // Settings and permissions (only owners may widen anything; the server enforces it).
    func setRole(room: String, handle: String, role: Role) async throws
    func removeMember(room: String, handle: String) async throws
    func agentPolicy(room: String) async throws -> [AgentPolicy]
    func setAgentPolicy(room: String, policy: AgentPolicy) async throws
    func invites(room: String) async throws -> [Invite]
    func createInvite(room: String, role: Role, expiresDays: Int) async throws -> CreatedInvite
    func revokeInvite(room: String, invite: String) async throws
    func tokens() async throws -> [AccessToken]
    func revokeToken(id: String) async throws
    func audit(room: String) async throws -> [AuditEntry]
}

public extension VicheService {
    func send(room: String, body: String, clientMsgID: String) async throws -> SendResult {
        try await send(room: room, body: body, clientMsgID: clientMsgID, threadRoot: nil, alsoToChannel: false)
    }
}
