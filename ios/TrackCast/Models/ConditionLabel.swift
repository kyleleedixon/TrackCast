import SwiftUI

enum ConditionLabel: String, Decodable, CaseIterable {
    case heavy
    case tacky
    case slick
    case drySlick = "dry_slick"

    var title: String {
        switch self {
        case .heavy: return "Heavy"
        case .tacky: return "Tacky"
        case .slick: return "Slick"
        case .drySlick: return "Dry-slick"
        }
    }

    /// Heavy = dark brown, Tacky = amber, Slick = gray, Dry-slick = light tan.
    var color: Color {
        switch self {
        case .heavy: return Theme.heavy
        case .tacky: return Theme.tacky
        case .slick: return Theme.slick
        case .drySlick: return Theme.drySlick
        }
    }

    /// Text color that stays readable on `color`.
    var onColor: Color {
        switch self {
        case .heavy: return .white
        case .tacky, .slick, .drySlick: return .black
        }
    }
}
