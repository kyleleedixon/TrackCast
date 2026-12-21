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
        cached = session
        if let data = try? JSONEncoder().encode(session) { Keychain.save(data) }
        return session.accessToken
    }

    private static func request(path: String, body: [String: String]) async throws -> Session {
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

    static func save(_ data: Data) {
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
