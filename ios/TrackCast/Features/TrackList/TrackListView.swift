import SwiftUI

@MainActor
@Observable
final class TrackListModel {
    var tracks: [TrackSummary] = []
    var isLoading = false
    var error: String?
    var isSample = false
    var nearbyOn = false
    /// "How was last night?" for tracks this phone reported from.
    var prompts: [ReportPrompt] = []
    var location: (lat: Double, lon: Double)?

    private let api = APIClient()
    private let locator = LocationService()

    func load(query: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            if AppConfig.isBackendConfigured {
                tracks = try await api.fetchTracks(query: query, near: nearbyOn ? location : nil)
                isSample = false
            } else {
                let sample = try APIClient.loadSample()
                let row = TrackSummary(sample: sample)
                let matches = query.isEmpty || row.name.localizedCaseInsensitiveContains(query)
                tracks = matches ? [row] : []
                isSample = true
            }
            error = nil
        } catch {
            if tracks.isEmpty { self.error = error.localizedDescription }
        }
    }

    func loadPrompts() async {
        guard AppConfig.isBackendConfigured else { return }
        let all = (try? await api.fetchMyReportPrompts()) ?? []
        prompts = all.filter { !ReportedEvenings.contains(trackID: $0.trackID, date: $0.eveningDate) }
    }

    func toggleNearby(query: String) async {
        if nearbyOn {
            nearbyOn = false
            await load(query: query)
            return
        }
        do {
            let coord = try await locator.currentLocation()
            location = (coord.latitude, coord.longitude)
            nearbyOn = true
            error = nil
            await load(query: query)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The tracks in one state, for the grouped list.
private struct StateGroup: Identifiable {
    let id: String       // state code, or "?" when unknown
    let name: String
    let tracks: [TrackSummary]
}

struct TrackListView: View {
    @Environment(FavoritesStore.self) private var favorites
    @State private var model = TrackListModel()
    @State private var query = ""
    /// States the user has opened. All start collapsed.
    @State private var expandedStates: Set<String> = []
    @State private var showSuggest = false
    @State private var showProfile = false
    @State private var openPrompt: ReportPrompt?

    /// Browsing everything: group by state. Searching or sorting by distance: one flat list.
    private var groupByState: Bool { query.isEmpty && !model.nearbyOn && !model.isSample }

    private var stateGroups: [StateGroup] {
        let byState = Dictionary(grouping: model.tracks) { $0.state ?? "?" }
        return byState.map { code, tracks in
            StateGroup(id: code, name: tracks.first?.stateName ?? code, tracks: tracks.sorted { $0.name < $1.name })
        }
        .sorted { $0.name < $1.name }
    }

    private var favoriteTracks: [TrackSummary] {
        model.tracks.filter { favorites.contains($0.id) }
    }

    var body: some View {
        List {
            if model.isSample {
                Section {
                    Text("Sample data: the live server isn't connected in this build, so only the sample track is listed.")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .listRowBackground(Theme.card)
            }
            if let error = model.error {
                Section {
                    Text(error)
                        .foregroundStyle(Theme.warning)
                }
                .listRowBackground(Theme.card)
            }
            if query.isEmpty && !model.isSample && !model.tracks.isEmpty {
                Section { suggestButton }
            }
            if !model.prompts.isEmpty && query.isEmpty {
                Section("How was last night?") {
                    ForEach(model.prompts) { prompt in
                        Button { openPrompt = prompt } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(prompt.name).font(.headline).foregroundStyle(Color.white)
                                    Text("Rate \(Fmt.weekdayName(prompt.eveningDate))'s forecast").font(.subheadline).foregroundStyle(Theme.accent)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .listRowBackground(Theme.card)
                    }
                }
            }
            if !favoriteTracks.isEmpty && query.isEmpty {
                Section("Favorites") {
                    ForEach(favoriteTracks) { track in row(track) }
                }
            }
            if groupByState && !model.tracks.isEmpty {
                ForEach(stateGroups) { group in
                    Section {
                        stateHeader(group)
                        if expandedStates.contains(group.id) {
                            ForEach(group.tracks) { track in row(track) }
                        }
                    }
                }
            } else {
                Section(model.nearbyOn ? "Nearest tracks" : (query.isEmpty ? "All tracks" : "Results")) {
                    if model.tracks.isEmpty && !model.isLoading && model.error == nil {
                        Text(query.isEmpty ? "No tracks yet." : "No tracks match \"\(query)\".")
                            .foregroundStyle(Theme.secondaryText)
                    }
                    if !query.isEmpty && !model.isSample {
                        suggestButton
                    }
                    ForEach(model.tracks) { track in row(track) }
                }
            }
            if query.isEmpty && !model.isSample && !model.tracks.isEmpty {
                Section { suggestButton }
            }
            Section {
                Text("Tonight's call is the middle of the evening (about 7:30–9 PM). Track locations © OpenStreetMap contributors.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Tracks")
        .searchable(text: $query, prompt: "Track, city or state")
        .sheet(item: $openPrompt) { prompt in
            PromptReportLoader(prompt: prompt) {
                model.prompts.removeAll { $0.id == prompt.id }
            }
        }
        .task { await model.loadPrompts() }
        .sheet(isPresented: $showSuggest) {
            SuggestTrackView(prefillName: model.tracks.isEmpty ? query : "")
        }
        .sheet(isPresented: $showProfile) { ProfileView() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !model.isSample {
                    Button { showSuggest = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Suggest a missing track")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !model.isSample {
                    Button { showProfile = true } label: { Image(systemName: "person.crop.circle") }
                        .accessibilityLabel("Your profile, points and leaderboard")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Task { await model.toggleNearby(query: query) }
                } label: {
                    Label("Nearby", systemImage: model.nearbyOn ? "location.fill" : "location")
                        .labelStyle(.titleAndIcon)
                }
                .accessibilityHint(model.nearbyOn ? "Stops sorting by distance" : "Sorts tracks by distance from you")
            }
        }
        .overlay {
            if model.isLoading && model.tracks.isEmpty {
                ProgressView()
            }
        }
        .task(id: query) {
            // Runs on appear, then again (debounced) whenever the search text changes.
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 300_000_000) }
            if !Task.isCancelled { await model.load(query: query) }
        }
        .refreshable { await model.load(query: query) }
    }

    private var suggestButton: some View {
        Button { showSuggest = true } label: {
            Label("Can't find your track? Suggest it", systemImage: "plus.circle.fill")
                .font(.headline)
                .foregroundStyle(Theme.accent)
        }
        .listRowBackground(Theme.card)
    }

    private func stateHeader(_ group: StateGroup) -> some View {
        let open = expandedStates.contains(group.id)
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if open { expandedStates.remove(group.id) } else { expandedStates.insert(group.id) }
            }
        } label: {
            HStack {
                Text(group.name)
                    .font(.headline)
                    .foregroundStyle(Color.white)
                Spacer()
                Text("\(group.tracks.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Theme.card)
        .accessibilityLabel("\(group.name), \(group.tracks.count) tracks")
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityHint(open ? "Hides these tracks" : "Shows these tracks")
    }

    private func row(_ track: TrackSummary) -> some View {
        NavigationLink(value: track) {
            TrackRow(track: track, isFavorite: favorites.contains(track.id))
        }
        .listRowBackground(Theme.card)
        .swipeActions(edge: .trailing) {
            Button {
                favorites.toggle(track.id)
            } label: {
                Label(favorites.contains(track.id) ? "Unfavorite" : "Favorite",
                      systemImage: favorites.contains(track.id) ? "star.slash" : "star")
            }
            .tint(Theme.accent)
        }
    }
}

private struct TrackRow: View {
    let track: TrackSummary
    let isFavorite: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                    }
                    Text(track.name)
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(track.place)
                    if let miles = track.distanceMiles {
                        Text("· \(Int(miles.rounded())) mi")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 8)
            TonightChip(label: track.tonightLabel, rainRisk: track.tonightRainRisk)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct TonightChip: View {
    let label: ConditionLabel?
    let rainRisk: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text("TONIGHT")
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(Theme.secondaryText)
            if rainRisk {
                Label("Rain", systemImage: "cloud.rain.fill")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.rain)
                    .labelStyle(.titleAndIcon)
            } else if let label {
                Text(label.title)
                    .font(.footnote.weight(.heavy))
                    .foregroundStyle(label.onColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(label.color)
                    .clipShape(Capsule())
            } else {
                Text("—")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(minWidth: 72)
    }
}

/// Loads what we called for the prompt's evening, then shows the report sheet.
private struct PromptReportLoader: View {
    let prompt: ReportPrompt
    let onSent: () -> Void
    @State private var call: EveningCall?

    var body: some View {
        Group {
            if let call {
                PostRaceSheet(trackID: prompt.trackID, trackName: prompt.name, evening: call, onSent: onSent)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background)
            }
        }
        .task {
            let evenings = (try? await APIClient().fetchReportableEvenings(trackID: prompt.trackID)) ?? []
            call = evenings.first { $0.date == prompt.eveningDate } ?? EveningCall(date: prompt.eveningDate, prediction: nil)
        }
    }
}
