import Foundation

enum ForecastVerdict: String, CaseIterable, Identifiable {
    case spotOn = "spot_on"
    case tooWet = "too_wet"
    case tooDry = "too_dry"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spotOn: return "Spot on"
        case .tooWet: return "Too wet"
        case .tooDry: return "Too dry"
        }
    }

    /// Spelled out, because "too wet" can be read two ways.
    var detail: String {
        switch self {
        case .spotOn: return "The forecast matched the track"
        case .tooWet: return "We called it wetter than it was"
        case .tooDry: return "We called it drier than it was"
        }
    }
}

/// An evening a racer can report on, and what TrackCast called for it.
struct EveningCall: Identifiable, Hashable {
    struct Prediction: Decodable, Hashable {
        let early: ConditionLabel?
        let middle: ConditionLabel?
        let late: ConditionLabel?
        let rainRisk: Bool
        let summary: String

        enum CodingKeys: String, CodingKey {
            case early, middle, late, summary
            case rainRisk = "rain_risk"
        }
    }

    let date: String
    let prediction: Prediction?
    var id: String { date }

    /// "Saturday" from "YYYY-MM-DD".
    var weekday: String { Fmt.weekdayName(date) }
}

struct ReportPrompt: Decodable, Identifiable, Hashable {
    let trackID: String
    let name: String
    let eveningDate: String
    var id: String { trackID + eveningDate }

    enum CodingKeys: String, CodingKey {
        case trackID = "track_id"
        case name
        case eveningDate = "evening_date"
    }
}

struct PostRaceReport {
    let trackID: String
    let eveningDate: String
    var early: ConditionLabel?
    var middle: ConditionLabel?
    var late: ConditionLabel?
    var verdict: ForecastVerdict
    var watered: Bool
    var comment: String
}

/// Remembers which evenings this phone already reported, to hide the prompt.
enum ReportedEvenings {
    private static let key = "reportedEvenings"

    static func contains(trackID: String, date: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains("\(trackID)|\(date)")
    }

    static func add(trackID: String, date: String) {
        var all = UserDefaults.standard.stringArray(forKey: key) ?? []
        all.append("\(trackID)|\(date)")
        UserDefaults.standard.set(Array(all.suffix(200)), forKey: key)
    }

    static func clearAll() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
