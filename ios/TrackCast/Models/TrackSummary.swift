import Foundation

/// One row of the track list (from the `track_list` database function).
struct TrackSummary: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let city: String?
    let state: String?
    /// Full state name ("Iowa"), for grouping the list.
    let stateName: String?
    let lat: Double
    let lon: Double
    let status: String
    let distanceMiles: Double?
    let tonightLabel: ConditionLabel?
    let tonightRainRisk: Bool
    let forecastUpdatedAt: String?

    var isUnverified: Bool { status == "unverified" }

    var place: String {
        [city, state].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static func == (lhs: TrackSummary, rhs: TrackSummary) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    enum CodingKeys: String, CodingKey {
        case id, name, city, state, lat, lon, status
        case stateName = "state_name"
        case distanceMiles = "distance_miles"
        case tonightLabel = "tonight_label"
        case tonightRainRisk = "tonight_rain_risk"
        case forecastUpdatedAt = "forecast_updated_at"
    }
}

extension TrackSummary {
    /// The seed track as a list row, for sample mode (no backend configured).
    init(sample payload: ForecastPayload) {
        let tonight = payload.evenings.first
        self.init(
            id: payload.track.id,
            name: payload.track.name,
            city: payload.track.city,
            state: payload.track.state,
            stateName: nil,
            lat: payload.track.lat,
            lon: payload.track.lon,
            status: payload.track.status,
            distanceMiles: nil,
            tonightLabel: tonight?.headline,
            tonightRainRisk: tonight?.rainRisk ?? false,
            forecastUpdatedAt: payload.computedAt
        )
    }
}
