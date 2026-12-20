import Foundation

enum APIError: LocalizedError {
    case notConfigured
    case badResponse
    case http(Int, String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "The TrackCast server isn't configured in this build."
        case .badResponse: return "Unexpected response from the server."
        case .http(let code, let body):
            return code == 404 ? "Track not found." : "Server error \(code). \(body.prefix(120))"
        case .decoding(let detail): return "Couldn't read the forecast (\(detail))."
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
        guard let base = AppConfig.supabaseURL, let key = AppConfig.supabaseKey else { throw APIError.notConfigured }
        var body: [String: Any] = ["track_id": trackID, "label": label.rawValue]
        if let location {
            body["lat"] = location.lat
            body["lon"] = location.lon
        }
        for attempt in 0..<2 {
            let token = try await AnonymousAuth.shared.accessToken(forceRefresh: attempt > 0)
            var request = URLRequest(url: base.appendingPathComponent("functions/v1/live-report"))
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            switch http.statusCode {
            case 200..<300:
                var summary: LiveSummary?
                if let raw = object["summary"], !(raw is NSNull),
                   let json = try? JSONSerialization.data(withJSONObject: raw) {
                    summary = try? JSONDecoder().decode(LiveSummary.self, from: json)
                }
                return .sent(onSite: (object["on_site"] as? Bool) ?? false, summary: summary)
            case 401 where attempt == 0:
                continue
            case 429:
                let seconds = (object["retry_after_seconds"] as? Int) ?? 900
                return .tooSoon(minutes: max(1, Int((Double(seconds) / 60).rounded(.up))))
            default:
                throw APIError.http(http.statusCode, (object["error"] as? String) ?? "")
            }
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
