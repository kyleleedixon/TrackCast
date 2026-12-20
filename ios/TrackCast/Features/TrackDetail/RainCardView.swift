import Charts
import SwiftUI

/// Rain at the track's exact spot over the 72 hours before 6 PM: the headline number,
/// day-by-day totals and an hourly bar chart.
struct RainCardView: View {
    let rain: Rain72h
    let eveningWeekday: String

    private struct Bar: Identifiable {
        let id: Int
        let inches: Double
    }

    private struct DayMark: Identifiable {
        let id: Int      // first hour index of the day
        let label: String
    }

    private var bars: [Bar] {
        rain.hourly.enumerated().map { Bar(id: $0.offset, inches: $0.element.mm / 25.4) }
    }

    private var dayMarks: [DayMark] {
        var marks: [DayMark] = []
        var lastDate = ""
        for (index, hour) in rain.hourly.enumerated() {
            let date = String(hour.time.prefix(10))
            if date != lastDate {
                let weekday = rain.days.first(where: { $0.date == date })?.weekday ?? ""
                marks.append(DayMark(id: index, label: weekday))
                lastDate = date
            }
        }
        return marks
    }

    private var maxInches: Double {
        max(0.1, bars.map(\.inches).max() ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "Rain at the track · last 72 hours")

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.inches(rain.totalMm))
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundStyle(rain.totalMm > 0 ? Theme.rain : Color.white)
                Text(rain.totalMm > 0 ? "before 6 PM \(Fmt.weekdayLong(eveningWeekday))" : "No rain")
                    .font(.headline)
                    .foregroundStyle(Theme.secondaryText)
            }

            HStack(spacing: 0) {
                ForEach(rain.days) { day in
                    VStack(spacing: 2) {
                        Text(day.sameDay ? "Today*" : day.weekday)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.secondaryText)
                        Text(Fmt.inches(day.mm))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(day.mm > 0 ? Theme.rain : Color.white)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            Chart {
                ForEach(bars) { bar in
                    BarMark(
                        x: .value("Hour", bar.id),
                        y: .value("Inches", bar.inches),
                        width: .fixed(3)
                    )
                    .foregroundStyle(Theme.rain)
                }
                ForEach(dayMarks) { mark in
                    RuleMark(x: .value("Day", mark.id))
                        .foregroundStyle(Color.white.opacity(0.18))
                        .annotation(position: .top, alignment: .leading) {
                            Text(mark.label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.secondaryText)
                        }
                }
            }
            .chartXScale(domain: 0...72)
            .chartYScale(domain: 0...maxInches)
            .chartXAxis(.hidden)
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
            .frame(height: 110)
            .accessibilityLabel("Hourly rain over the last 72 hours, total \(Fmt.inches(rain.totalMm))")

            Text("*Today = rain earlier today, before 6 PM (includes forecast rain).")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .card()
    }
}
