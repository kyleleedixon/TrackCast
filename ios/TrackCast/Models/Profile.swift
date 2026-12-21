import Foundation

/// The racer's own points and badges (my_profile). Works before joining the
/// leaderboard: points are counted either way, the name just makes them public.
struct MyProfile: Decodable {
    let displayName: String?
    let season: Int
    let seasonPoints: Int
    let totalPoints: Int
    let rank: Int?
    let tracksVisited: Int
    let statesVisited: Int
    let onsiteReports: Int
    let badges: [Badge]

    struct Badge: Decodable, Identifiable {
        let id: String
        let title: String
        let goal: Int
        let progress: Int

        var earned: Bool { progress >= goal }
        var fraction: Double { goal == 0 ? 1 : min(1, Double(progress) / Double(goal)) }

        var symbol: String {
            switch id {
            case "rookie": return "flag.checkered"
            case "first": return "sunrise.fill"
            case "sharp": return "scope"
            case "finder": return "mappin.and.ellipse"
            case let s where s.hasPrefix("states"): return "map.fill"
            default: return "road.lanes"
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name", season, seasonPoints = "season_points", totalPoints = "total_points"
        case rank, tracksVisited = "tracks_visited", statesVisited = "states_visited"
        case onsiteReports = "onsite_reports", badges
    }
}

struct LeaderboardRow: Decodable, Identifiable {
    let rank: Int
    let displayName: String
    let points: Int
    let tracks: Int
    let isMe: Bool

    var id: String { displayName }

    enum CodingKeys: String, CodingKey {
        case rank, displayName = "display_name", points, tracks, isMe = "is_me"
    }
}

/// Official posts from a verified track owner, last 18 hours.
struct TrackUpdates: Decodable {
    let verifiedOwner: Bool
    let iAmOwner: Bool
    let posts: [Post]

    struct Post: Decodable, Identifiable {
        let kind: TrackPostKind
        let message: String?
        let createdAt: String

        var id: String { createdAt + kind.rawValue }

        enum CodingKeys: String, CodingKey { case kind, message, createdAt = "created_at" }
    }

    enum CodingKeys: String, CodingKey {
        case verifiedOwner = "verified_owner", iAmOwner = "i_am_owner", posts
    }

    static let none = TrackUpdates(verifiedOwner: false, iAmOwner: false, posts: [])
}

enum TrackPostKind: String, Codable, CaseIterable, Identifiable {
    case racingTonight = "racing_tonight"
    case rainedOut = "rained_out"
    case delayed
    case watered
    case update

    var id: String { rawValue }

    var title: String {
        switch self {
        case .racingTonight: return "Racing tonight"
        case .rainedOut: return "Rained out"
        case .delayed: return "Delayed"
        case .watered: return "Track watered"
        case .update: return "Update"
        }
    }

    var symbol: String {
        switch self {
        case .racingTonight: return "flag.checkered"
        case .rainedOut: return "cloud.rain.fill"
        case .delayed: return "clock.fill"
        case .watered: return "drop.fill"
        case .update: return "megaphone.fill"
        }
    }
}

enum ClaimRole: String, CaseIterable, Identifiable {
    case owner, promoter, manager, staff
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct TrackClaim {
    let trackID: String
    var name = ""
    var role: ClaimRole = .owner
    var phone = ""
    var email = ""
    var website = ""
    var note = ""
}
