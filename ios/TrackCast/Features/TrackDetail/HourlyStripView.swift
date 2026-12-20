import SwiftUI

/// Hour-by-hour weather from 6 to 11 PM.
struct HourlyStripView: View {
    let hours: [HourPoint]
    let sunset: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: "Evening weather")
                Spacer()
                if !sunset.isEmpty {
                    Label("Sunset \(Fmt.clock(sunset))", systemImage: "sunset.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
            }

            HStack(alignment: .top, spacing: 0) {
                legend
                ForEach(hours) { hour in
                    column(hour)
                }
            }
        }
        .card()
    }

    private let rowLabels = ["", "Temp", "Humid", "Dew pt", "Wind", "Cloud", "Rain"]

    private var legend: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(rowLabels, id: \.self) { label in
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(height: 20, alignment: .leading)
            }
        }
        .frame(width: 52, alignment: .leading)
    }

    private func column(_ hour: HourPoint) -> some View {
        VStack(spacing: 10) {
            cell(Fmt.clock(hour.time), weight: .heavy, color: .white)
            cell(Fmt.tempF(hour.tempC), weight: .bold, color: .white, size: 17)
            cell(Fmt.percent(hour.rhPct))
            cell(Fmt.tempF(hour.dewPointC))
            cell(Fmt.mph(hour.windMs))
            cell(Fmt.percent(hour.cloudPct))
            cell(
                Fmt.percent(hour.precipProbPct),
                color: (hour.precipProbPct ?? 0) >= 30 ? Theme.rain : Theme.secondaryText
            )
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(Fmt.clock(hour.time)): \(Fmt.tempF(hour.tempC)), humidity \(Fmt.percent(hour.rhPct)), " +
            "dew point \(Fmt.tempF(hour.dewPointC)), wind \(Fmt.mph(hour.windMs)) miles per hour, " +
            "cloud \(Fmt.percent(hour.cloudPct)), rain chance \(Fmt.percent(hour.precipProbPct))"
        )
    }

    private func cell(_ text: String, weight: Font.Weight = .semibold, color: Color = Theme.secondaryText, size: CGFloat = 14) -> some View {
        Text(text)
            .font(.system(size: size, weight: weight).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(height: 20)
    }
}
