import SwiftUI

/// The row of evening tabs: Fri · Sat · Sun first, then the rest; tonight marked.
struct DayTabsView: View {
    let evenings: [Evening]
    let weekendCount: Int
    @Binding var selectedDate: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(evenings.enumerated()), id: \.element.id) { index, evening in
                    if index == weekendCount && weekendCount > 0 {
                        Rectangle()
                            .fill(Color.white.opacity(0.2))
                            .frame(width: 2, height: 56)
                            .padding(.horizontal, 4)
                    }
                    DayTab(evening: evening, isSelected: evening.date == selectedDate)
                        .onTapGesture { selectedDate = evening.date }
                        .accessibilityAddTraits(traits(for: evening))
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func traits(for evening: Evening) -> AccessibilityTraits {
        var traits: AccessibilityTraits = [.isButton]
        if evening.date == selectedDate { traits.insert(.isSelected) }
        return traits
    }
}

private struct DayTab: View {
    let evening: Evening
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(evening.isTonight ? "TONIGHT" : evening.weekday.uppercased())
                .font(.caption.weight(.heavy))
                .foregroundStyle(evening.isTonight ? Theme.accent : (isSelected ? Color.black : Color.white))
            Text(evening.isTonight ? evening.weekday : Fmt.shortDate(evening.date))
                .font(.callout.weight(.semibold))
                .foregroundStyle(isSelected ? Color.black : Theme.secondaryText)
            indicator
        }
        .frame(width: 76, height: 76)
        .background(isSelected ? Color.white : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(evening.isTonight ? Theme.accent : Theme.cardBorder, lineWidth: evening.isTonight ? 2 : 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var indicator: some View {
        if evening.rainRisk {
            Image(systemName: "cloud.rain.fill")
                .font(.callout)
                .foregroundStyle(Theme.rain)
        } else if let label = evening.headline {
            Capsule()
                .fill(label.color)
                .frame(width: 34, height: 8)
                .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1))
        }
    }

    private var accessibilityText: String {
        let day = evening.isTonight ? "Tonight" : Fmt.weekdayLong(evening.weekday)
        if evening.rainRisk { return "\(day), rain risk" }
        return "\(day), \(evening.headline?.title ?? "")"
    }
}
