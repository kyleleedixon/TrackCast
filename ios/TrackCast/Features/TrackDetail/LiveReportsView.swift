import SwiftUI

@MainActor
@Observable
final class LiveReportsModel {
    let trackID: String
    var summary: LiveSummary = .empty
    var loaded = false
    /// Evenings open for a post-race report (newest first).
    var reportEvenings: [EveningCall] = []

    private let api = APIClient()

    init(trackID: String) {
        self.trackID = trackID
    }

    func load() async {
        guard AppConfig.isBackendConfigured else { return }
        // Copy main-actor state into locals before running the two requests in parallel.
        let client = api
        let id = trackID
        async let fresh = try? client.fetchLiveSummary(trackID: id)
        async let evenings = try? client.fetchReportableEvenings(trackID: id)
        if let s = await fresh {
            summary = s
            loaded = true
        }
        reportEvenings = await evenings ?? []
    }
}

/// One compact card for everything racers send: the last 2 hours of live
/// reports, the "How's the track right now?" button, and (after a race night)
/// a one-line link to rate our forecast.
struct TrackReportsCard: View {
    let model: LiveReportsModel
    let trackName: String
    @State private var showLive = false
    @State private var rateEvening: EveningCall?
    @State private var rated: Set<String> = []

    private var eveningToRate: EveningCall? {
        model.reportEvenings.first { !rated.contains($0.date) && !ReportedEvenings.contains(trackID: model.trackID, date: $0.date) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Track reports")
            Text(model.summary.headline)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(model.summary.total2h > 0 ? Color.white : Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if model.summary.total2h > 0 {
                distributionBar
                details
            }
            Button {
                showLive = true
            } label: {
                Label("How's the track right now?", systemImage: "hand.raised.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Color.black)
            .controlSize(.large)
            if let evening = eveningToRate {
                Button {
                    rateEvening = evening
                } label: {
                    HStack {
                        Text("Raced or watched \(evening.weekday)? Rate our forecast")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 2)
                }
                .buttonStyle(.plain)
            }
        }
        .card()
        .sheet(isPresented: $showLive) {
            ReportSheet(trackID: model.trackID, trackName: trackName) { summary in
                if let summary { model.summary = summary } else { Task { await model.load() } }
            }
            .presentationDetents([.large])
        }
        .sheet(item: $rateEvening) { evening in
            PostRaceSheet(trackID: model.trackID, trackName: trackName, evening: evening) {
                rated.insert(evening.date)
            }
        }
    }

    private var distributionBar: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(ConditionLabel.allCases, id: \.self) { label in
                    let n = model.summary.count(label)
                    if n > 0 {
                        Rectangle()
                            .fill(label.color)
                            .frame(width: max(6, (geo.size.width - 6) * CGFloat(n) / CGFloat(model.summary.total2h)))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    private var details: some View {
        HStack(spacing: 12) {
            ForEach(ConditionLabel.allCases, id: \.self) { label in
                let n = model.summary.count(label)
                if n > 0 {
                    HStack(spacing: 4) {
                        Circle().fill(label.color).frame(width: 9, height: 9)
                        Text("\(label.title) \(n)")
                    }
                }
            }
            Spacer(minLength: 0)
            if model.summary.onSite2h > 0 {
                Text("\(model.summary.onSite2h) from the pits")
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.secondaryText)
    }
}

/// Four big buttons. Optionally uses location once to mark the report on-site.
struct ReportSheet: View {
    let trackID: String
    let trackName: String
    let onSent: (LiveSummary?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var atTrack = true
    @State private var sending: ConditionLabel?
    @State private var message: String?
    @State private var done = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Tap what the track is like right now at \(trackName).")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(ConditionLabel.allCases, id: \.self) { label in
                        Button { Task { await send(label) } } label: {
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(label.title)
                                        .font(.title2.weight(.heavy))
                                    Text(label.detail)
                                        .font(.subheadline)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                                if sending == label { ProgressView().tint(label.onColor) }
                            }
                            .foregroundStyle(label.onColor)
                            .padding(18)
                            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                            .background(label.color)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(sending != nil || done)
                        .accessibilityLabel("\(label.title): \(label.detail)")
                    }

                    Toggle(isOn: $atTrack) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("I'm at the track")
                                .font(.headline)
                                .foregroundStyle(Color.white)
                            Text("Uses your location once to mark this as from the pits. Your location is never shown or stored.")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .tint(Theme.accent)
                    .padding(.top, 4)

                    if let message {
                        Text(message)
                            .font(.headline)
                            .foregroundStyle(done ? Theme.accent : Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Track report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(done ? "Done" : "Cancel") { dismiss() }
                }
            }
        }
    }

    private func send(_ label: ConditionLabel) async {
        sending = label
        message = nil
        defer { sending = nil }
        var location: (lat: Double, lon: Double)?
        if atTrack {
            // If location is off, still send the report, just not as on-site.
            if let coord = try? await LocationService(precise: true).currentLocation() {
                location = (coord.latitude, coord.longitude)
            }
        }
        do {
            switch try await APIClient().sendLiveReport(trackID: trackID, label: label, location: location) {
            case .sent(let onSite, let summary):
                done = true
                message = onSite ? "Thanks! Counted as a report from the pits." : "Thanks! Your report is in."
                onSent(summary)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                dismiss()
            case .tooSoon(let minutes):
                message = "You already reported this track. You can send another in \(minutes) min."
            }
        } catch {
            message = error.localizedDescription
        }
    }
}
