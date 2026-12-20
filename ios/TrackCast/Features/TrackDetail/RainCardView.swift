import Charts
import SwiftUI

/// Rain at the track's exact spot over the 72 hours before 6 PM: the headline total,
/// one labeled bar per day, and an optional hour-by-hour chart.
struct RainCardView: View {
    let rain: Rain72h
    let eveningWeekday: String

    @State private var showHourly = false

    private var maxDayMm: Double {
        max(rain.days.map(\.mm).max() ?? 0, 2.54)   // scale bars to at least 0.10"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Rain at the track · last 72 hours")

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.inches(rain.totalMm))
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundStyle(rain.totalMm > 0 ? Theme.rain : Color.white)
                Text(rain.totalMm > 0 ? "before 6 PM \(Fmt.weekdayLong(eveningWeekday))" : "No rain")
                    .font(.headline)
                    .foregroundStyle(Theme.secondaryText)
            }

            HStack(alignment: .bottom, spacing: 10) {
                ForEach(rain.days) { day in
                    dayColumn(day)
                }
            }
            .frame(height: 150)

            DisclosureGroup(isExpanded: $showHourly) {
                hourlyChart
                    .padding(.top, 8)
            } label: {
                Text("Hour by hour")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white)
            }
            .tint(Theme.secondaryText)
        }
        .card()
    }

    private func dayColumn(_ day: RainDay) -> some View {
        let fraction = day.mm / maxDayMm
        return VStack(spacing: 6) {
            Text(day.mm > 0 ? Fmt.inches(day.mm) : "0\"")
                .font(.headline.monospacedDigit())
                .foregroundStyle(day.mm > 0 ? Theme.rain : Theme.secondaryText)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(day.mm > 0 ? Theme.rain : Color.white.opacity(0.12))
                .frame(height: max(4, 70 * fraction))
                .frame(maxHeight: 70, alignment: .bottom)
            VStack(spacing: 1) {
                Text(day.weekday)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.white)
                Text(caption(for: day))
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Fmt.weekdayLong(day.weekday)) \(caption(for: day)): \(Fmt.inches(day.mm)) of rain")
    }

    /// Which part of the day counts: the window starts and ends at 6 PM.
    private func caption(for day: RainDay) -> String {
        if day.sameDay { return "until 6 PM" }
        if day.partial { return "after 6 PM" }
        return "all day"
    }

    private var hourlyChart: some View {
        let hours = Array(rain.hourly.enumerated())
        let starts = hours.filter { $0.element.time.hasSuffix("T00:00") }.map(\.offset)
        let maxInches = max(0.05, (rain.hourly.map(\.mm).max() ?? 0) / 25.4)
        return Chart {
            ForEach(hours, id: \.offset) { item in
                BarMark(x: .value("Hour", item.offset), y: .value("Inches", item.element.mm / 25.4), width: .fixed(4))
                    .foregroundStyle(Theme.rain)
            }
            ForEach(starts, id: \.self) { start in
                RuleMark(x: .value("Midnight", start))
                    .foregroundStyle(Color.white.opacity(0.2))
            }
        }
        .chartXScale(domain: 0...72)
        .chartYScale(domain: 0...maxInches)
        .chartXAxis {
            AxisMarks(values: starts) { value in
                AxisValueLabel {
                    if let index = value.as(Int.self), index < rain.hourly.count {
                        Text(weekday(of: rain.hourly[index].time))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                AxisValueLabel {
                    if let inches = value.as(Double.self) {
                        Text(String(format: "%.2f\"", inches))
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .frame(height: 120)
        .accessibilityLabel("Hourly rain over the last 72 hours, total \(Fmt.inches(rain.totalMm))")
    }

    private func weekday(of time: String) -> String {
        let date = String(time.prefix(10))
        return rain.days.first(where: { $0.date == date })?.weekday ?? ""
    }
}
