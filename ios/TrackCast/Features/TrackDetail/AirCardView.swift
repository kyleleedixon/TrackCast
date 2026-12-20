import SwiftUI

/// Air numbers for fuel jetting at the start, middle and end of the evening.
/// TrackCast reports the air; it doesn't recommend jet sizes.
struct AirCardView: View {
    let hours: [HourPoint]

    /// 6 PM, about 8:30 PM, and 11 PM (or whatever hours exist).
    private var columns: [HourPoint] {
        let withAir = hours.filter { $0.grains != nil }
        guard let first = withAir.first, let last = withAir.last else { return [] }
        if withAir.count < 3 { return first.time == last.time ? [first] : [first, last] }
        return [first, withAir[withAir.count / 2], last]
    }

    var body: some View {
        if !columns.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Air · for jetting")
                // Value columns share the card's width equally and center their numbers.
                Grid(alignment: .center, horizontalSpacing: 8, verticalSpacing: 10) {
                    GridRow {
                        Text("")
                            .gridColumnAlignment(.leading)
                        ForEach(columns) { hour in
                            Text(Fmt.clock(String(hour.time.suffix(5))))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Theme.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    row("Grains of water") { $0.grains.map { "\(Int($0))" } ?? "—" }
                    row("Density altitude") { $0.densityAltitudeFt.map { "\(Self.feet($0)) ft" } ?? "—" }
                    row("Air density") { $0.airDensityPct.map { String(format: "%.1f%%", $0) } ?? "—" }
                    row("Pressure (track)") { $0.pressureInHg.map { String(format: "%.2f\"", $0) } ?? "—" }
                }
                Text(trend)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Higher grains and density altitude mean less oxygen in each breath of air. Use these with your own jetting chart.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .card()
        }
    }

    private func row(_ title: String, _ value: @escaping (HourPoint) -> String) -> some View {
        GridRow {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(columns) { hour in
                Text(value(hour))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// One plain sentence about how the air changes through the night.
    private var trend: String {
        guard let first = columns.first, let last = columns.last, first.time != last.time,
              let g0 = first.grains, let g1 = last.grains,
              let d0 = first.densityAltitudeFt, let d1 = last.densityAltitudeFt else {
            return "Air numbers for the evening."
        }
        let dGrains = Int((g1 - g0).rounded())
        let dAlt = Int((d1 - d0).rounded())
        let grainsText = abs(dGrains) < 3 ? "Moisture holds steady" : (dGrains > 0 ? "Moisture rises \(dGrains) grains" : "Moisture drops \(-dGrains) grains")
        let altText = abs(dAlt) < 150 ? "air density barely changes" : (dAlt < 0 ? "the air gets denser (density altitude down \(Self.feet(Double(-dAlt))) ft)" : "the air thins out (density altitude up \(Self.feet(Double(dAlt))) ft)")
        return "\(grainsText) and \(altText) from \(Fmt.clock(String(first.time.suffix(5)))) to \(Fmt.clock(String(last.time.suffix(5))))."
    }

    private static func feet(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(Int(value))"
    }
}
