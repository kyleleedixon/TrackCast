import SwiftUI

/// Dark, high-contrast palette for reading at the track at night.
/// Condition colors are the exact brand values; change them only here.
enum Theme {
    static let background = Color(hex: 0x14110E)
    static let card = Color(hex: 0x221E1A)
    static let cardBorder = Color.white.opacity(0.08)
    static let secondaryText = Color.white.opacity(0.65)
    static let accent = Color(hex: 0xF2A93B)          // same amber as Tacky

    // Condition colors
    static let heavy = Color(hex: 0x7A4E2C)           // brown
    static let tacky = Color(hex: 0xF2A93B)           // amber
    static let slick = Color(hex: 0xD9C29A)           // tan
    static let black = Color(hex: 0x7E858C)           // gunmetal gray (not true black, so it shows on the dark background)

    static let rain = Color(red: 0.35, green: 0.65, blue: 1.0)
    static let warning = Color(red: 1.0, green: 0.42, blue: 0.32)
}

extension Color {
    /// Color from a 0xRRGGBB value.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

/// A rounded dark card.
struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.cardBorder, lineWidth: 1)
            )
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.footnote.weight(.bold))
            .foregroundStyle(Theme.secondaryText)
            .tracking(1.2)
    }
}
