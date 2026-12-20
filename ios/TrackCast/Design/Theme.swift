import SwiftUI

/// Dark, high-contrast palette for reading at the track at night.
enum Theme {
    static let background = Color(red: 0.055, green: 0.055, blue: 0.063)   // #0E0E10
    static let card = Color(red: 0.11, green: 0.11, blue: 0.125)           // #1C1C20
    static let cardBorder = Color.white.opacity(0.08)
    static let secondaryText = Color.white.opacity(0.65)
    static let accent = Color(red: 0.949, green: 0.663, blue: 0.0)         // amber

    // Condition colors
    static let heavy = Color(red: 0.36, green: 0.22, blue: 0.12)           // dark brown #5C381F
    static let tacky = Color(red: 0.949, green: 0.663, blue: 0.0)          // amber #F2A900
    static let slick = Color(red: 0.62, green: 0.62, blue: 0.65)           // gray #9E9EA6
    static let drySlick = Color(red: 0.87, green: 0.79, blue: 0.64)        // light tan #DEC9A3

    static let rain = Color(red: 0.35, green: 0.65, blue: 1.0)
    static let warning = Color(red: 1.0, green: 0.42, blue: 0.32)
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
