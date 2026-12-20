import Foundation

/// Crowd reports for one track over the last 2 hours (from `live_summary`).
struct LiveSummary: Decodable, Equatable {
    let total2h: Int
    let total1h: Int
    let onSite2h: Int
    let heavy: Int
    let tacky: Int
    let slick: Int
    let black: Int
    let latestAt: String?

    enum CodingKeys: String, CodingKey {
        case total2h = "total_2h"
        case total1h = "total_1h"
        case onSite2h = "on_site_2h"
        case heavy, tacky, slick, black
        case latestAt = "latest_at"
    }

    static let empty = LiveSummary(total2h: 0, total1h: 0, onSite2h: 0, heavy: 0, tacky: 0, slick: 0, black: 0, latestAt: nil)

    func count(_ label: ConditionLabel) -> Int {
        switch label {
        case .heavy: return heavy
        case .tacky: return tacky
        case .slick: return slick
        case .black: return black
        }
    }

    /// "6 reports in the last hour: mostly Tacky".
    var headline: String {
        guard total2h > 0 else { return "No reports in the last 2 hours." }
        let window = total1h == total2h ? "the last hour" : "the last 2 hours"
        let noun = total2h == 1 ? "report" : "reports"
        // Most reports first; ties keep wettest-to-driest order.
        let ranked = ConditionLabel.allCases.enumerated()
            .map { (label: $0.element, n: count($0.element), order: $0.offset) }
            .sorted { $0.n != $1.n ? $0.n > $1.n : $0.order < $1.order }
            .map { ($0.label, $0.n) }
        let top = ranked[0]
        let call: String
        if top.1 == total2h {
            call = total2h == 1 ? top.0.title : "all \(top.0.title)"
        } else if Double(top.1) / Double(total2h) >= 0.5 && top.1 > ranked[1].1 {
            call = "mostly \(top.0.title)"
        } else {
            call = "mixed, \(ranked[0].0.title) and \(ranked[1].0.title)"
        }
        return "\(total2h) \(noun) in \(window): \(call)"
    }
}

enum LiveReportResult {
    case sent(onSite: Bool, summary: LiveSummary?)
    case tooSoon(minutes: Int)
}
