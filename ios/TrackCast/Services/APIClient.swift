import Foundation

enum APIError: LocalizedError {
    case notConfigured
    case badResponse
    case http(Int, String)
    case decoding(String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "The TrackCast server isn't configured in this build."
        case .badResponse: return "Unexpected response from the server."
        case .http(let code, let body):
            return code == 404 ? "Track not found." : "Server error \(code). \(body.prefix(120))"
        case .decoding(let detail): return "Couldn't read the forecast (\(detail))."
        case .message(let text): return text
        }
    }
}

/// Talks only to TrackCast's Supabase backend. The app never calls weather APIs directly.
struct APIClient {
    var session: URLSession = .shared

    func fetchForecast(trackID: String) async throws -> ForecastPayload {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else {
            throw APIError.notConfigured
        }
        var components = URLComponents(
            url: base.appendingPathComponent("functions/v1/forecast"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "track_id", value: trackID)]
        guard let url = components?.url else { throw APIError.badResponse }

        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue(key, forHTTPHeaderField: "apikey")
        // Legacy anon keys are JWTs and also go in Authorization; new publishable keys don't.
        if key.hasPrefix("eyJ") {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try Self.decode(data)
    }

    /// Track list: search text and/or the user's (rounded) location for distance sorting.
    func fetchTracks(query: String, near: (lat: Double, lon: Double)?) async throws -> [TrackSummary] {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else {
            throw APIError.notConfigured
        }
        var body: [String: Any] = ["p_limit": 500]
        if !query.isEmpty { body["p_query"] = query }
        if let near {
            body["p_lat"] = near.lat
            body["p_lon"] = near.lon
        }
        var request = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/track_list"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        if key.hasPrefix("eyJ") {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        do {
            return try JSONDecoder().decode([TrackSummary].self, from: data)
        } catch {
            throw APIError.decoding("track list")
        }
    }

    // MARK: Live reports

    /// Anyone can read the 2-hour summary; it holds counts only.
    func fetchLiveSummary(trackID: String) async throws -> LiveSummary {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else { throw APIError.notConfigured }
        var request = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/live_summary"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        if key.hasPrefix("eyJ") { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["p_track_id": trackID])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw APIError.badResponse }
        return (try? JSONDecoder().decode([LiveSummary].self, from: data))?.first ?? .empty
    }

    /// Sends "How's the track right now?" as this phone's anonymous user.
    /// `location` is used once by the server to work out on-site; it isn't stored.
    func sendLiveReport(trackID: String, label: ConditionLabel, location: (lat: Double, lon: Double)?) async throws -> LiveReportResult {
        var body: [String: Any] = ["track_id": trackID, "label": label.rawValue]
        if let location {
            body["lat"] = location.lat
            body["lon"] = location.lon
        }
        let (status, object) = try await callFunction("live-report", body: body)
        switch status {
        case 200..<300:
            var summary: LiveSummary?
            if let raw = object["summary"], !(raw is NSNull),
               let json = try? JSONSerialization.data(withJSONObject: raw) {
                summary = try? JSONDecoder().decode(LiveSummary.self, from: json)
            }
            return .sent(onSite: (object["on_site"] as? Bool) ?? false, summary: summary)
        case 429:
            let seconds = (object["retry_after_seconds"] as? Int) ?? 900
            return .tooSoon(minutes: max(1, Int((Double(seconds) / 60).rounded(.up))))
        default:
            throw APIError.http(status, (object["error"] as? String) ?? "")
        }
    }

    // MARK: Post-race reports

    /// Evenings a post-race report can be about right now (newest first), with what we called.
    func fetchReportableEvenings(trackID: String) async throws -> [EveningCall] {
        let dates: [[String: String]] = try await publicRPC("report_evenings", body: ["p_track_id": trackID])
        var calls: [EveningCall] = []
        for row in dates {
            guard let date = row["evening_date"] else { continue }
            let call: [EveningCall.Prediction] = (try? await publicRPC("evening_call", body: ["p_track_id": trackID, "p_evening_date": date])) ?? []
            calls.append(EveningCall(date: date, prediction: call.first))
        }
        return calls
    }

    /// Tracks this phone sent live reports from last night, without a post-race report yet.
    func fetchMyReportPrompts() async throws -> [ReportPrompt] {
        guard await AnonymousAuth.shared.hasSession() else { return [] }
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else { throw APIError.notConfigured }
        let token = try await AnonymousAuth.shared.accessToken()
        var request = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/my_report_prompts"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = Data("{}".utf8)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return [] }
        return (try? JSONDecoder().decode([ReportPrompt].self, from: data)) ?? []
    }

    func sendPostRaceReport(_ report: PostRaceReport) async throws -> Bool {
        var body: [String: Any] = [
            "track_id": report.trackID, "evening_date": report.eveningDate,
            "verdict": report.verdict.rawValue, "watered": report.watered,
        ]
        if let early = report.early { body["early"] = early.rawValue }
        if let middle = report.middle { body["middle"] = middle.rawValue }
        if let late = report.late { body["late"] = late.rawValue }
        if !report.comment.isEmpty { body["comment"] = report.comment }
        let (status, object) = try await callFunction("post-race-report", body: body)
        guard (200..<300).contains(status) else { throw APIError.message(Self.messageText(object, status: status)) }
        return (object["on_site"] as? Bool) ?? false
    }

    /// Calls a public database function with the publishable key.
    private func publicRPC<T: Decodable>(_ name: String, body: [String: String]) async throws -> T {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else { throw APIError.notConfigured }
        var request = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/\(name)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        if key.hasPrefix("eyJ") { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw APIError.badResponse }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Profile, leaderboard, owners

    func fetchMyProfile() async throws -> MyProfile {
        try JSONDecoder().decode(MyProfile.self, from: try await userRPC("my_profile", body: [:]))
    }

    /// "ok", "taken", "blocked" or "invalid".
    func setDisplayName(_ name: String) async throws -> String {
        try JSONDecoder().decode(String.self, from: try await userRPC("set_display_name", body: ["p_name": name]))
    }

    func leaveLeaderboard() async throws { _ = try await userRPC("leave_leaderboard", body: [:]) }

    func deleteMyData() async throws {
        _ = try await userRPC("delete_my_data", body: [:])
        await AnonymousAuth.shared.signOut()
        ReportedEvenings.clearAll()
    }

    /// Signed in if this phone has a session (so "is_me" can be marked); public otherwise.
    func fetchLeaderboard(scope: String = "all", key: String? = nil) async throws -> [LeaderboardRow] {
        var body: [String: Any] = ["p_scope": scope]
        if let key { body["p_key"] = key }
        let data = await AnonymousAuth.shared.hasSession()
            ? try await userRPC("leaderboard", body: body)
            : try await rawPublicRPC("leaderboard", body: body)
        return try JSONDecoder().decode([LeaderboardRow].self, from: data)
    }

    func fetchTrackUpdates(trackID: String) async throws -> TrackUpdates {
        let data = await AnonymousAuth.shared.hasSession()
            ? try await userRPC("track_updates", body: ["p_track_id": trackID])
            : try await rawPublicRPC("track_updates", body: ["p_track_id": trackID])
        return try JSONDecoder().decode(TrackUpdates.self, from: data)
    }

    /// "ok", "already", "needs_account", "not_found" or "too_many".
    func claimTrack(_ claim: TrackClaim) async throws -> String {
        let body: [String: Any] = [
            "p_track_id": claim.trackID, "p_name": claim.name, "p_role": claim.role.rawValue,
            "p_phone": claim.phone, "p_email": claim.email, "p_website": claim.website, "p_note": claim.note,
        ]
        return try JSONDecoder().decode(String.self, from: try await userRPC("claim_track", body: body))
    }

    /// "ok", "not_owner" or "too_many".
    func postTrackUpdate(trackID: String, kind: TrackPostKind, message: String) async throws -> String {
        let body: [String: Any] = ["p_track_id": trackID, "p_kind": kind.rawValue, "p_message": message]
        return try JSONDecoder().decode(String.self, from: try await userRPC("post_track_update", body: body))
    }

    /// Calls a database function as this phone's user, refreshing the session once on 401.
    private func userRPC(_ name: String, body: [String: Any]) async throws -> Data {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else { throw APIError.notConfigured }
        for attempt in 0..<2 {
            let token = try await AnonymousAuth.shared.accessToken(forceRefresh: attempt > 0)
            var request = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/\(name)"))
            request.httpMethod = "POST"
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 && attempt == 0 { continue }
            guard (200..<300).contains(status) else { throw APIError.http(status, String(data: data, encoding: .utf8) ?? "") }
            return data
        }
        throw APIError.badResponse
    }

    private func rawPublicRPC(_ name: String, body: [String: Any]) async throws -> Data {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else { throw APIError.notConfigured }
        var request = URLRequest(url: base.appendingPathComponent("rest/v1/rpc/\(name)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        if key.hasPrefix("eyJ") { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw APIError.badResponse }
        return data
    }

    // MARK: Suggestions and flags

    func suggestTrack(_ request: TrackSuggestion) async throws -> SuggestionResult {
        var body: [String: Any] = [:]
        if let confirm = request.confirmTrackID {
            body["confirm_track_id"] = confirm
        } else {
            body["name"] = request.name
            body["lat"] = request.lat
            body["lon"] = request.lon
            if request.force { body["force"] = true }
        }
        if !request.note.isEmpty { body["note"] = request.note }
        let (status, object) = try await callFunction("submit-track", body: body)
        guard (200..<300).contains(status) else { throw APIError.message(Self.messageText(object, status: status)) }
        switch object["status"] as? String {
        case "possible_duplicates":
            let raw = (object["candidates"] as? [[String: Any]]) ?? []
            return .possibleDuplicates(raw.compactMap(DuplicateCandidate.init(json:)))
        case "exists":
            return .alreadyListed
        default:
            return .saved(backers: (object["backers"] as? Int) ?? 1)
        }
    }

    func flagTrack(trackID: String, kind: FlagKind, note: String) async throws {
        var body: [String: Any] = ["track_id": trackID, "kind": kind.rawValue]
        if !note.isEmpty { body["note"] = note }
        let (status, object) = try await callFunction("flag-track", body: body)
        guard (200..<300).contains(status) else { throw APIError.message(Self.messageText(object, status: status)) }
    }

    private static func messageText(_ object: [String: Any], status: Int) -> String {
        (object["message"] as? String) ?? (object["error"] as? String).flatMap { $0 == "too_many" ? nil : $0 }
            ?? (status == 429 ? "That's the limit for today. Thanks for helping!" : "Something went wrong (\(status)). Try again.")
    }

    /// POSTs to an Edge Function as this phone's anonymous user, refreshing the session once on 401.
    private func callFunction(_ name: String, body: [String: Any]) async throws -> (Int, [String: Any]) {
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else { throw APIError.notConfigured }
        for attempt in 0..<2 {
            let token = try await AnonymousAuth.shared.accessToken(forceRefresh: attempt > 0)
            var request = URLRequest(url: base.appendingPathComponent("functions/v1/\(name)"))
            request.httpMethod = "POST"
            request.timeoutInterval = 25
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
            if http.statusCode == 401 && attempt == 0 { continue }
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            return (http.statusCode, object)
        }
        throw APIError.badResponse
    }

    static func decode(_ data: Data) throws -> ForecastPayload {
        do {
            return try JSONDecoder().decode(ForecastPayload.self, from: data)
        } catch let DecodingError.keyNotFound(key, _) {
            throw APIError.decoding("missing \(key.stringValue)")
        } catch let DecodingError.typeMismatch(_, context) {
            throw APIError.decoding(context.codingPath.map(\.stringValue).joined(separator: "."))
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    /// Bundled real forecast (generated by `npm run preview -- --json`), shown
    /// only when the backend isn't configured, with a visible "Sample data" banner.
    static func loadSample() throws -> ForecastPayload {
        guard let url = Bundle.main.url(forResource: "SampleForecast", withExtension: "json") else {
            throw APIError.notConfigured
        }
        return try decode(Data(contentsOf: url))
    }
}
