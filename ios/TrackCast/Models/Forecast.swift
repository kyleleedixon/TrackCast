import Foundation

// Mirrors the payload built by supabase/functions/_shared/forecast/buildForecast.ts
// (contract: docs/API.md). Numbers are decoded as Double so ints and floats both work.

struct ForecastPayload: Decodable {
    let payloadVersion: Int
    let modelVersion: String
    let computedAt: String
    let track: TrackInfo
    let sources: Sources
    let evenings: [Evening]
    /// True when the server couldn't refresh and returned its last copy.
    let stale: Bool?
}

struct TrackInfo: Decodable {
    let id: String
    let name: String
    let city: String?
    let state: String?
    let lat: Double
    let lon: Double
    let status: String
    let clayPct: Double?
    let timezone: String

    var isUnverified: Bool { status == "unverified" }

    var place: String {
        [city, state].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct Sources: Decodable {
    let forecast: String
    let rain: String
    let soil: String?
}

struct Evening: Decodable, Identifiable, Hashable {
    var id: String { date }

    let date: String          // "YYYY-MM-DD", track-local
    let weekday: String       // "Fri"
    let leadDays: Int
    let isTonight: Bool
    let sunset: String        // "HH:MM", track-local
    let predictionId: Int?
    let rainRisk: Bool
    let rainRiskDetail: RainRiskDetail?
    let periods: [Period]
    let comeback: Bool
    let confidence: String    // "low" | "medium" | "high"
    let confidenceReasons: [String]
    /// "low" | "medium" | "high": chance the Late period goes Black. Nil with a rain-risk warning.
    let rubberRisk: String?
    let rubberRiskFactors: [String]?
    let summary: String
    let notes: [String]
    let rain72h: Rain72h
    let hourly: [HourPoint]

    static func == (lhs: Evening, rhs: Evening) -> Bool { lhs.date == rhs.date }
    func hash(into hasher: inout Hasher) { hasher.combine(date) }

    /// The middle period's label: the headline for a day tab.
    var headline: ConditionLabel? {
        if rainRisk { return nil }
        return periods.first(where: { $0.key == "middle" })?.label
    }
}

struct RainRiskDetail: Decodable {
    let maxProbPct: Double
    let totalMm: Double
    let peakTime: String
}

struct Period: Decodable, Identifiable {
    var id: String { key }
    let key: String           // "early" | "middle" | "late"
    let label: ConditionLabel?
    let moisture: Double

    var title: String {
        switch key {
        case "early": return "Early"
        case "middle": return "Middle"
        case "late": return "Late"
        default: return key.capitalized
        }
    }

    var timeRange: String {
        switch key {
        case "early": return "6–7:30"
        case "middle": return "7:30–9"
        case "late": return "9–11"
        default: return ""
        }
    }
}

struct Rain72h: Decodable {
    let totalMm: Double
    let hourly: [RainHour]
    let days: [RainDay]
}

struct RainHour: Decodable {
    let time: String
    let mm: Double
}

struct RainDay: Decodable, Identifiable {
    var id: String { date }
    let date: String
    let weekday: String
    let mm: Double
    let partial: Bool
    let sameDay: Bool
}

struct HourPoint: Decodable, Identifiable {
    var id: String { time }
    let time: String          // "YYYY-MM-DDTHH:MM", track-local
    let tempC: Double
    let rhPct: Double
    let dewPointC: Double
    let windMs: Double
    let cloudPct: Double
    let precipMm: Double
    let precipProbPct: Double?
    // Jetting numbers (nil on older payloads or when pressure is missing).
    let grains: Double?
    let densityAltitudeFt: Double?
    let airDensityPct: Double?
    let pressureInHg: Double?
}
