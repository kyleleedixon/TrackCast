import SwiftUI

/// Early → Middle → Late as three colored segments.
struct ConditionTimelineView: View {
    let periods: [Period]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Track conditions")
            HStack(spacing: 4) {
                ForEach(periods) { period in
                    segment(period)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func segment(_ period: Period) -> some View {
        let label = period.label
        let fill = label?.color ?? Theme.card
        let textColor: Color = label?.onColor ?? Color.white
        return VStack(spacing: 4) {
            Text(period.title.uppercased())
                .font(.caption.weight(.heavy))
                .opacity(0.8)
            Text(label?.title ?? "–")
                .font(.system(size: 22, weight: .heavy))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(period.timeRange)
                .font(.caption.weight(.semibold))
                .opacity(0.8)
        }
        .foregroundStyle(textColor)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(fill)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(period.title): \(label?.title ?? "no call")")
    }
}

/// The plain-English call, confidence and comeback note.
struct CallCard: View {
    let evening: Evening

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(evening.summary)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            ConfidenceRow(confidence: evening.confidence, reasons: evening.confidenceReasons)
            if let risk = evening.rubberRisk {
                RubberRiskRow(risk: risk, factors: evening.rubberRiskFactors ?? [])
            }
        }
        .card()
    }
}

/// "Rubber risk late: Medium": the chance the track goes Black (rubbered up) late.
struct RubberRiskRow: View {
    let risk: String
    let factors: [String]

    private var level: Int {
        switch risk {
        case "high": return 3
        case "medium": return 2
        default: return 1
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Theme.black)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
                Text("Rubber risk late: \(risk.capitalized)")
                    .font(.headline)
                    .foregroundStyle(level >= 2 ? Color.white : Theme.secondaryText)
            }
            if level >= 2 && !factors.isEmpty {
                Text(factors.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ConfidenceRow: View {
    let confidence: String
    let reasons: [String]

    private var filled: Int {
        switch confidence {
        case "high": return 3
        case "medium": return 2
        default: return 1
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(i < filled ? Theme.accent : Color.white.opacity(0.18))
                            .frame(width: 14, height: 8)
                    }
                }
                Text("\(confidence.capitalized) confidence")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            if !reasons.isEmpty {
                Text(reasons.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Shown instead of a condition call when rain is likely during the evening.
struct RainRiskCard: View {
    let evening: Evening

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "cloud.heavyrain.fill")
                    .font(.system(size: 32))
                Text("RAIN RISK")
                    .font(.system(size: 28, weight: .heavy))
            }
            .foregroundStyle(Theme.rain)
            Text(evening.summary)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            ConfidenceRow(confidence: evening.confidence, reasons: evening.confidenceReasons)
        }
        .card()
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.rain, lineWidth: 2)
        )
    }
}
