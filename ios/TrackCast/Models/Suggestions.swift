import Foundation

struct TrackSuggestion {
    var name = ""
    var lat = 0.0
    var lon = 0.0
    var note = ""
    /// "It's a different track": skip the duplicate check.
    var force = false
    /// "Yes, that one": back a pending suggestion instead of making a new one.
    var confirmTrackID: String?
}

struct DuplicateCandidate: Identifiable, Hashable {
    let id: String
    let name: String
    let place: String
    let pending: Bool
    let distanceMiles: Double
    let backers: Int

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, let name = json["name"] as? String else { return nil }
        self.id = id
        self.name = name
        place = [json["city"] as? String, json["state"] as? String].compactMap { $0 }.joined(separator: ", ")
        pending = (json["pending"] as? Bool) ?? false
        distanceMiles = (json["distance_miles"] as? Double) ?? Double((json["distance_miles"] as? Int) ?? 0)
        backers = (json["backers"] as? Int) ?? 0
    }
}

enum SuggestionResult {
    case possibleDuplicates([DuplicateCandidate])
    case alreadyListed
    case saved(backers: Int)
}

enum FlagKind: String, CaseIterable, Identifiable {
    case wrongLocation = "wrong_location"
    case wrongName = "wrong_name"
    case closed
    case duplicate
    case notDirt = "not_dirt"
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wrongLocation: return "Wrong location on the map"
        case .wrongName: return "Wrong or misspelled name"
        case .closed: return "Track has closed for good"
        case .duplicate: return "Listed twice"
        case .notDirt: return "Not a dirt track"
        case .other: return "Something else"
        }
    }
}
