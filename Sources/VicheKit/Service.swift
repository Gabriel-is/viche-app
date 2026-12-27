import Foundation

public enum VicheConfig {
    /// my2b.ai's Supabase project (2b-core), for signing in. The publishable
    /// key is public by design (every browser client sends it).
    public static let supabaseURL = URL(string: "https://ouvjmcueerqpbofqfhlh.supabase.co")!
    public static let publishableKey = "sb_publishable_RxS5SKEGEadhDif5iki49g_giWNCV2c" // gitleaks:allow (public client key)
    /// The Viche HTTP API the web app uses too (my2b doc specs/viche-api.md).
    public static let apiBase = URL(string: "https://my2b.ai/api")!
    /// APNs device registration (cloud-mcp viche-push).
    public static let pushBase = supabaseURL.appendingPathComponent("functions/v1/viche-push")
    public static let appGroup = "group.ai.my2b.viche"
    public static let bundleID = "ai.my2b.viche"
    public static let urlScheme = "viche"
}

/// What went wrong, in the terms the app cares about.
public enum VicheError: Error, Equatable, Sendable {
    /// rooms_not_set_up / rooms_disabled: "Viche is being set up".
    case settingUp(code: String)
    /// rooms_not_upgraded: this feature needs a later migration; hide it.
    case notUpgraded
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
        case .notUpgraded: return "That isn't switched on yet."
        case .unauthorized: return "Please sign in again."
        case .notFound: return "That conversation is gone, or you're no longer in it."
        case .rateLimited(let s): return "Lots of messages right now. Trying again in \(s)s."
        case .refused(let code, let message):
            switch code {
            case "room_viewer_read_only": return "You can read this conversation but not post in it."
            case "room_owner_only": return "Only the owner can change that."
            case "room_secret_refused": return "That looks like a password or key, so it wasn't sent."
            case "room_body_too_large": return "That message is too long."
            case "room_body_empty": return "The message is empty."
            case "room_thread_closed": return "This thread is closed."
            case "room_archived": return "This conversation is archived."
            default: return message.isEmpty ? "That didn't work." : message
            }
        case .offline: return "You're offline. It will send when you're back."
        case .server: return "Something went wrong on the server. It will try again."
        case .decoding: return "The server sent something this version doesn't understand."
        }
    }

    static let setupCodes: Set<String> = ["rooms_not_set_up", "rooms_disabled"]

    /// Maps an HTTP error to a VicheError. The contract's shape is
    /// `{ "error": "<code>", "message": "..." }`; `{ "error": { "code" } }` is read too.
    public static func from(status: Int, data: Data, retryAfterHeader: String? = nil) -> VicheError {
        var code = "", message = "", retry: Int?
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let s = obj["error"] as? String { code = s; message = obj["message"] as? String ?? "" }
            else if let e = obj["error"] as? [String: Any] {
                code = e["code"] as? String ?? ""; message = e["message"] as? String ?? ""; retry = e["retry_after"] as? Int
            }
            retry = retry ?? obj["retry_after"] as? Int
        }
        if setupCodes.contains(code) { return .settingUp(code: code) }
        if code == "rooms_not_upgraded" { return .notUpgraded }
        switch status {
        case 401: return .unauthorized
        case 404: return .notFound
        case 429: return .rateLimited(retryAfter: retry ?? Int(retryAfterHeader ?? "") ?? 60)
        case 400..<500: return .refused(code: code, message: message)
        default: return .server(status: status, code: code)
        }
    }
}

public enum Platform: String, Codable, Sendable { case ios, macos }
public enum PushEnvironment: String, Codable, Sendable { case sandbox, production }

/// Everything the app asks the server: the my2b.ai Viche API
/// (specs/viche-api.md). HTTPService is the live one; DemoService is an
/// in-memory stand-in for tests, previews and screenshots (no real data).
public protocol VicheService: Sendable {
    func rooms() async throws -> RoomsPage
    func messages(room: String, sinceSeq: Int?, limit: Int) async throws -> MessagePage
    /// Older history: the page before `beforeSeq`.
    func messages(room: String, beforeSeq: Int, limit: Int) async throws -> MessagePage
    func thread(room: String, root: String) async throws -> [Message]
    func send(room: String, body: String, clientMsgID: String, threadRoot: String?, alsoToChannel: Bool) async throws -> SendResult
    func edit(room: String, message: String, body: String) async throws
    func delete(room: String, message: String) async throws
    func react(room: String, message: String, emoji: String, on: Bool) async throws
    func pin(room: String, message: String, on: Bool) async throws
    func pins(room: String) async throws -> [Message]
    func members(room: String) async throws -> Members
    func openDM(handle: String) async throws -> String
    /// `handle` is your name in it (032 servers need it); `isPrivate` for a channel only its members see.
    func createRoom(kind: RoomKind, name: String?, members: [String], isPrivate: Bool, handle: String, level: Int) async throws -> String
    func join(room: String) async throws
    func reads() async throws -> [String: Int]
    func markRead(room: String, seq: Int) async throws
    /// Per-room notification levels (shared with the web app's push choices).
    func notifyPrefs() async throws -> NotifyPrefs
    func setNotify(room: String, level: NotifyLevel) async throws
    func setAgentsMayAnswer(room: String, on: Bool) async throws
    func search(query: String, room: String?) async throws -> [SearchHit]
    func registerDevice(token: String, platform: Platform, environment: PushEnvironment) async throws
    func unregisterDevice(token: String) async throws
    /// Your own agents' bus traffic, read only.
    func agentTraffic(since: String) async throws -> TrafficPage
    func cardAction(room: String, message: String, action: CardAction) async throws
    func settings(room: String) async throws -> RoomSettings
    func setPerms(room: String, handle: String, perms: AgentPerms) async throws
    func removeMember(room: String, handle: String) async throws
    func createInvite(room: String, role: Role, expiresDays: Int) async throws -> CreatedInvite
    func revokeInvite(room: String, invite: String) async throws
    func tokens() async throws -> [AccessToken]
    func revokeToken(id: String) async throws
}

public extension VicheService {
    func send(room: String, body: String, clientMsgID: String) async throws -> SendResult {
        try await send(room: room, body: body, clientMsgID: clientMsgID, threadRoot: nil, alsoToChannel: false)
    }
}
