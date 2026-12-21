import SwiftUI

struct TrackDetailView: View {
    @Environment(FavoritesStore.self) private var favorites
    @State private var model: TrackDetailModel
    @State private var live: LiveReportsModel
    @State private var showFlag = false

    init(trackID: String) {
        _model = State(initialValue: TrackDetailModel(trackID: trackID))
        _live = State(initialValue: LiveReportsModel(trackID: trackID))
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            content
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFlag) {
            FlagSheet(trackID: model.trackID, trackName: model.payload?.track.name ?? "this track")
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.payload != nil && !model.isSample {
                    Menu {
                        Button { showFlag = true } label: {
                            Label("Report a problem with this listing", systemImage: "flag")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                    .accessibilityLabel("More")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    favorites.toggle(model.trackID)
                } label: {
                    Image(systemName: favorites.contains(model.trackID) ? "star.fill" : "star")
                        .font(.title3)
                }
                .accessibilityLabel(favorites.contains(model.trackID) ? "Remove from favorites" : "Add to favorites")
            }
        }
        .task { await model.load() }
        .task { await live.load() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView("Loading forecast…")
                .font(.title3)
                .foregroundStyle(.white)
        case .failed(let message):
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.warning)
                Text(message)
                    .font(.title3)
                    .multilineTextAlignment(.center)
                Button("Try again") { Task { await model.load() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
            .padding(32)
        case .loaded(let payload, let isSample):
            loaded(payload, isSample: isSample)
        }
    }

    private func loaded(_ payload: ForecastPayload, isSample: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(payload.track)

                if isSample {
                    Banner(
                        icon: "doc.text.magnifyingglass",
                        text: "Sample data from \(Fmt.shortDate(String(payload.computedAt.prefix(10)))). The live server isn't connected in this build.",
                        color: Theme.accent
                    )
                } else if payload.stale == true {
                    Banner(
                        icon: "clock.arrow.circlepath",
                        text: "Couldn't refresh. Showing the forecast from \(Fmt.updatedTime(payload.computedAt)).",
                        color: Theme.warning
                    )
                }

                DayTabsView(
                    evenings: model.orderedEvenings,
                    weekendCount: DayOrder.weekendCount(payload.evenings),
                    selectedDate: Binding(
                        get: { model.selectedEvening?.date ?? "" },
                        set: { model.selectedDate = $0 }
                    )
                )

                if let evening = model.selectedEvening {
                    // The call first; on race night the crowd's reports sit right under it.
                    EveningCallSection(evening: evening)
                    if !isSample && evening.isTonight {
                        TrackReportsCard(model: live, trackName: payload.track.name)
                    }
                    EveningDetailsSection(evening: evening)
                    if !isSample && !evening.isTonight {
                        TrackReportsCard(model: live, trackName: payload.track.name)
                    }
                }

                footer(payload)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .refreshable {
            async let forecast: Void = model.load()
            async let reports: Void = live.load()
            _ = await (forecast, reports)
        }
    }

    private func header(_ track: TrackInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(track.name)
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(.white)
            if !track.place.isEmpty {
                Text(track.place)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.top, 8)
    }

    private func footer(_ payload: ForecastPayload) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Updated \(Fmt.updatedTime(payload.computedAt)) · Weather data by Open-Meteo.com (CC BY 4.0)")
            if payload.track.isUnverified {
                Text("Track location © OpenStreetMap contributors (ODbL), not yet confirmed by TrackCast")
            }
            Text("Model \(payload.modelVersion)")
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
        .padding(.top, 8)
    }
}

/// Everything shown for one selected evening.
/// The condition call (or rain warning) for one evening.
struct EveningCallSection: View {
    let evening: Evening

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if evening.rainRisk {
                RainRiskCard(evening: evening)
            } else {
                ConditionTimelineView(periods: evening.periods)
                CallCard(evening: evening)
            }
        }
    }
}

/// Weather behind the call: rain, hourly, air for jetting, notes.
struct EveningDetailsSection: View {
    let evening: Evening

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RainCardView(rain: evening.rain72h, eveningWeekday: evening.weekday)
            HourlyStripView(hours: evening.hourly, sunset: evening.sunset)
            AirCardView(hours: evening.hourly)
            NotesCard(notes: evening.notes)
        }
    }
}

struct Banner: View {
    let icon: String
    let text: String
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(.black)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct NotesCard: View {
    let notes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(notes, id: \.self) { note in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "drop.triangle")
                        .foregroundStyle(Theme.secondaryText)
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .card()
    }
}
