import SwiftUI

/// On the track page: "Raced here Saturday? How did we do?"
struct PostRaceCard: View {
    let trackID: String
    let trackName: String
    let evenings: [EveningCall]
    @State private var open: EveningCall?
    @State private var reported: Set<String> = []

    private var pending: [EveningCall] {
        evenings.filter { !reported.contains($0.date) && !ReportedEvenings.contains(trackID: trackID, date: $0.date) }
    }

    var body: some View {
        if let next = pending.first {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: "After the races")
                Text("Raced or watched here \(next.weekday)? Tell us how the track really was.")
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Your report teaches TrackCast this track's habits.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                HStack {
                    ForEach(pending.prefix(2)) { evening in
                        Button("Rate \(evening.weekday)") { open = evening }
                            .buttonStyle(.bordered)
                            .tint(Theme.accent)
                    }
                }
            }
            .card()
            .sheet(item: $open) { evening in
                PostRaceSheet(trackID: trackID, trackName: trackName, evening: evening) {
                    reported.insert(evening.date)
                }
            }
        }
    }
}

/// The post-race report: what each part of the night was like, and how the forecast did.
struct PostRaceSheet: View {
    let trackID: String
    let trackName: String
    let evening: EveningCall
    let onSent: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var early: ConditionLabel?
    @State private var middle: ConditionLabel?
    @State private var late: ConditionLabel?
    @State private var verdict: ForecastVerdict?
    @State private var watered = false
    @State private var comment = ""
    @State private var sending = false
    @State private var message: String?
    @State private var done = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if done {
                        Label("Thanks! This helps the next forecast.", systemImage: "checkmark.circle.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.top, 24)
                    } else {
                        form
                    }
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("\(evening.weekday) at \(trackName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(done ? "Done" : "Cancel") { dismiss() } }
            }
        }
    }

    @ViewBuilder
    private var form: some View {
        if let call = evening.prediction {
            VStack(alignment: .leading, spacing: 4) {
                Text("WE CALLED").font(.caption.weight(.heavy)).foregroundStyle(Theme.secondaryText)
                Text(call.summary).font(.headline).foregroundStyle(Color.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .card()
        }

        Text("What was the track like?")
            .font(.title3.weight(.bold))
            .foregroundStyle(Color.white)
        Text("Skip any part you didn't see.")
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryText)
        periodPicker("Early (6–7:30)", selection: $early)
        periodPicker("Middle (7:30–9)", selection: $middle)
        periodPicker("Late (9–11)", selection: $late)

        Text("How did the forecast do?")
            .font(.title3.weight(.bold))
            .foregroundStyle(Color.white)
            .padding(.top, 4)
        ForEach(ForecastVerdict.allCases) { option in
            Button { verdict = option } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.title).font(.headline).foregroundStyle(Color.white)
                        Text(option.detail).font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Image(systemName: verdict == option ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(verdict == option ? Theme.accent : Theme.secondaryText)
                }
                .padding(14)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(verdict == option ? .isSelected : [])
        }

        Toggle(isOn: $watered) {
            VStack(alignment: .leading, spacing: 2) {
                Text("They watered during the night").font(.headline).foregroundStyle(Color.white)
                Text("Watering changes everything, so we won't learn from this night.")
                    .font(.footnote).foregroundStyle(Theme.secondaryText)
            }
        }
        .tint(Theme.accent)

        TextField("Anything else? (optional)", text: $comment, axis: .vertical)
            .lineLimit(2...4)
            .padding(12)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

        if let message {
            Text(message).font(.headline).foregroundStyle(Theme.warning)
        }

        Button {
            Task { await send() }
        } label: {
            HStack {
                if sending { ProgressView().tint(.black) }
                Text("Send report").font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.accent)
        .foregroundStyle(Color.black)
        .controlSize(.large)
        .disabled(sending || verdict == nil)
    }

    private func periodPicker(_ title: String, selection: Binding<ConditionLabel?>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 6) {
                ForEach(ConditionLabel.allCases, id: \.self) { label in
                    let on = selection.wrappedValue == label
                    Button {
                        selection.wrappedValue = on ? nil : label
                    } label: {
                        Text(label.title)
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(on ? label.onColor : Color.white)
                            .background(on ? label.color : Theme.card)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(label.color, lineWidth: on ? 0 : 1.5))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title): \(label.title)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private func send() async {
        guard let verdict else { return }
        sending = true
        message = nil
        defer { sending = false }
        let report = PostRaceReport(trackID: trackID, eveningDate: evening.date, early: early, middle: middle, late: late,
                                    verdict: verdict, watered: watered,
                                    comment: comment.trimmingCharacters(in: .whitespacesAndNewlines))
        do {
            _ = try await APIClient().sendPostRaceReport(report)
            ReportedEvenings.add(trackID: trackID, date: evening.date)
            done = true
            onSent()
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}
