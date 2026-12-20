import SwiftUI

/// Track conditions, wettest to driest: Heavy, Tacky, Slick, Black (rubbered up).
enum ConditionLabel: String, Decodable, CaseIterable {
    case heavy
    case tacky
    case slick
    case black

    var title: String {
        switch self {
        case .heavy: return "Heavy"
        case .tacky: return "Tacky"
        case .slick: return "Slick"
        case .black: return "Black"
        }
    }

    /// One-line meaning, for report buttons and accessibility.
    var detail: String {
        switch self {
        case .heavy: return "Wet and deep"
        case .tacky: return "Grippy, the sweet spot"
        case .slick: return "Dry and losing grip"
        case .black: return "Rubbered up: hard and dry with tire rubber on top"
        }
    }

    /// Heavy #7A4E2C · Tacky #F2A93B · Slick #D9C29A · Black #7E858C
    var color: Color {
        switch self {
        case .heavy: return Theme.heavy
        case .tacky: return Theme.tacky
        case .slick: return Theme.slick
        case .black: return Theme.black
        }
    }

    /// Text color that stays readable on `color`.
    var onColor: Color {
        switch self {
        case .heavy: return .white
        case .tacky, .slick, .black: return .black
        }
    }
}
