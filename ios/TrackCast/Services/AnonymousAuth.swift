import CryptoKit
import Foundation
import Security

/// Each install gets an anonymous Supabase user: no sign-up, no email. The
/// session (access + refresh token) is kept in the Keychain so reports from
/// this phone stay linked to one anonymous ID.
actor AnonymousAuth {
    static let shared = AnonymousAuth()

    enum AuthError: LocalizedError {
        case disabled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .disabled: return "Reports aren't switched on yet. Try again later."
            case .failed(let detail): return "Couldn't connect to TrackCast (\(detail))."
            }
        }
    }

    private struct Session: Codable {
        let accessToken: String
        let refreshToken: String
        let expiresAt: Double
    }

    private var cached: Session?
    private var inFlight: Task<Session, Error>?

    /// Whether this phone has signed in before (never creates a session).
    func hasSession() -> Bool {
        cached != nil || Keychain.load() != nil
    }

    /// True once the racer has signed in with Apple (the profile then survives a new phone).
    func isAppleAccount() -> Bool {
        guard let token = (cached ?? Keychain.load().flatMap { try? JSONDecoder().decode(Session.self, from: $0) })?.accessToken
        else { return false }
        return !(Self.claims(token)["is_anonymous"] as? Bool ?? true)
    }

    /// A random nonce for Sign in with Apple: Apple gets its SHA-256, Supabase gets the raw value.
    static func makeNonce() -> (raw: String, hashed: String) {
        let raw = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let hashed = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return (raw, hashed)
    }

    /// Exchanges Apple's identity token for a TrackCast session and moves this
    /// phone's anonymous reports, points and name into that account.
    func signInWithApple(idToken: String, rawNonce: String) async throws {
        let previous = cached ?? Keychain.load().flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
        let session = try await Self.request(path: "auth/v1/token?grant_type=id_token",
                                             body: ["provider": "apple", "id_token": idToken, "nonce": rawNonce])
        if let previous, Self.claims(previous.accessToken)["is_anonymous"] as? Bool == true {
            // Best effort: if this fails the reports stay with the old anonymous ID.
            try? await Self.link(appleToken: session.accessToken, anonymousToken: previous.accessToken)
        }
        store(session)
    }

    /// Forgets this phone's session. The next report starts a fresh anonymous ID.
    func signOut() {
        cached = nil
        Keychain.delete()
    }

    private func store(_ session: Session) {
        cached = session
        if let data = try? JSONEncoder().encode(session) { Keychain.save(data) }
    }

    private static func link(appleToken: String, anonymousToken: String) async throws {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else { throw APIError.notConfigured }
        var request = URLRequest(url: base.appendingPathComponent("functions/v1/link-account"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(appleToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["anonymous_token": anonymousToken])
        _ = try await URLSession.shared.data(for: request)
    }

    /// The (unverified) claims in a JWT, only used to read is_anonymous locally.
    private static func claims(_ jwt: String) -> [String: Any] {
        let parts = jwt.split(separator: ".")
        guard parts.count > 1 else { return [:] }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// A valid access token, signing in or refreshing as needed.
    func accessToken(forceRefresh: Bool = false) async throws -> String {
        let current = cached ?? Keychain.load().flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
        if let current, !forceRefresh, current.expiresAt - 60 > Date().timeIntervalSince1970 {
            cached = current
            return current.accessToken
        }
        if let inFlight {
            return try await inFlight.value.accessToken
        }
        let task = Task { () throws -> Session in
            if let current {
                if let refreshed = try? await Self.request(path: "auth/v1/token?grant_type=refresh_token",
                                                           body: ["refresh_token": current.refreshToken]) {
                    return refreshed
                }
            }
            return try await Self.request(path: "auth/v1/signup", body: [:])
        }
        inFlight = task
        defer { inFlight = nil }
        let session = try await task.value
        store(session)
        return session.accessToken
    }

    fileprivate static func request(path: String, body: [String: String]) async throws -> Session {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey,
              let url = URL(string: base.absoluteString + "/" + path) else {
            throw APIError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            if (object["error_code"] as? String) == "anonymous_provider_disabled" { throw AuthError.disabled }
            if (object["error_code"] as? String) == "provider_disabled" { throw AuthError.failed("Apple sign-in isn't switched on yet") }
            throw AuthError.failed("\(status)")
        }
        guard let access = object["access_token"] as? String, let refresh = object["refresh_token"] as? String else {
            throw AuthError.failed("no session")
        }
        let expiresAt = (object["expires_at"] as? Double)
            ?? Date().timeIntervalSince1970 + ((object["expires_in"] as? Double) ?? 3600)
        return Session(accessToken: access, refreshToken: refresh, expiresAt: expiresAt)
    }
}

/// Minimal Keychain storage for the session.
private enum Keychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "TrackCast",
        kSecAttrAccount as String: "anonymous-session",
    ]

    static func load() -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }

    static func save(_ data: Data) {
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
