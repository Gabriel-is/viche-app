import Foundation
import Security

/// A my2b.ai login (Supabase Auth). Lives only in the Keychain.
public struct AuthSession: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var userID: String
    public var email: String?

    public init(accessToken: String, refreshToken: String, expiresAt: Date, userID: String, email: String?) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.expiresAt = expiresAt
        self.userID = userID; self.email = email
    }

    public var needsRefresh: Bool { expiresAt.timeIntervalSinceNow < 60 }
}

/// Where the session is kept. Keychain in the app; in memory in tests.
public protocol SecureStore: Sendable {
    func load() -> AuthSession?
    func save(_ session: AuthSession) throws
    func clear()
}

public final class MemoryStore: SecureStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: AuthSession?
    public init(_ value: AuthSession? = nil) { self.value = value }
    public func load() -> AuthSession? { lock.lock(); defer { lock.unlock() }; return value }
    public func save(_ session: AuthSession) throws { lock.lock(); value = session; lock.unlock() }
    public func clear() { lock.lock(); value = nil; lock.unlock() }
}

/// The Keychain, shared with the widget extension through an access group
/// when the build is signed with one (falls back to the app's own items).
/// Never prints or logs what it stores.
public final class KeychainStore: SecureStore, @unchecked Sendable {
    let service: String
    let account = "session"
    let accessGroup: String?

    public init(service: String = "ai.my2b.viche.session", accessGroup: String? = KeychainStore.sharedGroup) {
        self.service = service; self.accessGroup = accessGroup
    }

    /// "<TeamID>.ai.my2b.viche.shared", read from the signed entitlements at run time.
    public static var sharedGroup: String? {
        Bundle.main.object(forInfoDictionaryKey: "VicheKeychainGroup") as? String
    }

    private func query(group: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group, !group.isEmpty, !group.contains("$(") { q[kSecAttrAccessGroup as String] = group }
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        return q
    }

    public func load() -> AuthSession? {
        for g in [accessGroup, nil] {
            var q = query(group: g)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
               let s = try? JSONDecoder().decode(AuthSession.self, from: data) {
                return s
            }
            if accessGroup == nil { break }
        }
        return nil
    }

    public func save(_ session: AuthSession) throws {
        let data = try JSONEncoder().encode(session)
        // Update in place, so the widget never reads "no login" mid-save.
        for g in [accessGroup, nil] {
            let attrs: [String: Any] = [kSecValueData as String: data]
            if SecItemUpdate(query(group: g) as CFDictionary, attrs as CFDictionary) == errSecSuccess { return }
            if accessGroup == nil { break }
        }
        var lastStatus = errSecSuccess
        for g in [accessGroup, nil] {
            var q = query(group: g)
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            lastStatus = SecItemAdd(q as CFDictionary, nil)
            if lastStatus == errSecSuccess { return }
            if accessGroup == nil { break }
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(lastStatus))
    }

    public func clear() {
        SecItemDelete(query(group: accessGroup) as CFDictionary)
        SecItemDelete(query(group: nil) as CFDictionary)
    }
}

/// Supabase Auth (GoTrue) for the my2b.ai account.
public struct AuthClient: Sendable {
    public var baseURL: URL
    public var apiKey: String
    public var urlSession: URLSession

    public init(baseURL: URL = VicheConfig.supabaseURL, apiKey: String = VicheConfig.publishableKey, urlSession: URLSession = .shared) {
        self.baseURL = baseURL; self.apiKey = apiKey; self.urlSession = urlSession
    }

    struct TokenResponse: Decodable {
        var accessToken: String
        var refreshToken: String
        var expiresIn: Double?
        var expiresAt: Double?
        struct User: Decodable { var id: String; var email: String? }
        var user: User
    }

    func token(grant: String, body: [String: String]) async throws -> AuthSession {
        var comps = URLComponents(url: baseURL.appendingPathComponent("auth/v1/token"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "grant_type", value: grant)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "apikey")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 20
        let data: Data, resp: URLResponse
        do { (data, resp) = try await urlSession.data(for: req) } catch { throw VicheError.offline }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 400 || status == 401 || status == 422 { throw VicheError.unauthorized }
            throw VicheError.server(status: status, code: "auth")
        }
        let dec = JSONDecoder(); dec.keyDecodingStrategy = .convertFromSnakeCase
        guard let t = try? dec.decode(TokenResponse.self, from: data) else { throw VicheError.decoding }
        let exp = t.expiresAt.map { Date(timeIntervalSince1970: $0) } ?? Date().addingTimeInterval(t.expiresIn ?? 3600)
        return AuthSession(accessToken: t.accessToken, refreshToken: t.refreshToken, expiresAt: exp, userID: t.user.id, email: t.user.email)
    }

    public func signIn(email: String, password: String) async throws -> AuthSession {
        try await token(grant: "password", body: ["email": email, "password": password])
    }

    public func refresh(_ session: AuthSession) async throws -> AuthSession {
        try await token(grant: "refresh_token", body: ["refresh_token": session.refreshToken])
    }

    public func signOut(_ session: AuthSession) async {
        // scope=local: sign out this device only, not every browser and device.
        var comps = URLComponents(url: baseURL.appendingPathComponent("auth/v1/logout"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "scope", value: "local")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(apiKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        _ = try? await urlSession.data(for: req)
    }
}

/// Hands out a fresh access token, refreshing (once, shared) when it is about to expire.
public actor TokenProvider {
    let store: SecureStore
    let auth: AuthClient
    let mayRefresh: Bool
    private var refreshing: Task<AuthSession, Error>?

    /// mayRefresh false (the widget): use the login only while it is fresh,
    /// never spend the single-use refresh token behind the app's back.
    public init(store: SecureStore, auth: AuthClient, mayRefresh: Bool = true) {
        self.store = store; self.auth = auth; self.mayRefresh = mayRefresh
    }

    public func current(forceRefresh: Bool = false) async throws -> String {
        guard let s = store.load() else { throw VicheError.unauthorized }
        if !forceRefresh && !s.needsRefresh { return s.accessToken }
        guard mayRefresh else { throw VicheError.unauthorized }
        if let r = refreshing { return try await r.value.accessToken }
        let task = Task { () throws -> AuthSession in
            let n = try await auth.refresh(s)
            try store.save(n)
            return n
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value.accessToken
    }
}

/// This app install's own secret, made once and kept in the Keychain. It
/// is sent with the push device registration so that knowing a device's
/// push token alone can't move that device to another account (the server
/// stores only its SHA-256). It belongs to the install, not the person, so
/// sign-out keeps it: someone else signing in on this phone can take the
/// device over, a stranger with only the token can't.
public enum InstallIdentity {
    static let service = "ai.my2b.viche.install"

    /// nil when the Keychain can't be read right now (e.g. before first
    /// unlock): registration waits rather than send a secret that would
    /// change the install's mind.
    public static func current() -> String? {
        switch read() {
        case .found(let v) where valid(v): return v
        case .found: SecItemDelete(query() as CFDictionary) // an unusable stored value: replace it
        case .unavailable: return nil
        case .missing: break
        }
        let v = make()
        switch write(v) {
        case errSecSuccess: return v
        case errSecDuplicateItem:
            if case .found(let existing) = read(), valid(existing) { return existing }
            return nil
        default:
            // Builds without a usable Keychain (unsigned Mac builds): the secret
            // only binds the device to this install, so UserDefaults is enough.
            UserDefaults.standard.set(v, forKey: service)
            return v
        }
    }

    public static func valid(_ s: String) -> Bool {
        s.count >= 32 && s.count <= 128 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    static func make() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &rng) }
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func query() -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "install"]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        return q
    }

    enum ReadResult { case found(String), missing, unavailable }

    static func read() -> ReadResult {
        var q = query(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data, let v = String(data: d, encoding: .utf8) { return .found(v) }
        if let v = UserDefaults.standard.string(forKey: service), valid(v) { return .found(v) }
        return status == errSecItemNotFound || status == errSecMissingEntitlement ? .missing : .unavailable
    }

    static func write(_ v: String) -> OSStatus {
        var q = query()
        q[kSecValueData as String] = Data(v.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil)
    }
}
