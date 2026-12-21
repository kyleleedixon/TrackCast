import MapKit
import SwiftUI

/// "Can't find your track?" Name + a pin on the oval. The server checks for
/// duplicates first; new tracks wait for review before they appear.
struct SuggestTrackView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var note = ""
    @State private var pin: CLLocationCoordinate2D?
    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 39.5, longitude: -96.0),
        span: MKCoordinateSpan(latitudeDelta: 28, longitudeDelta: 40)))
    @State private var sending = false
    @State private var locating = false
    @State private var message: String?
    @State private var candidates: [DuplicateCandidate] = []
    @State private var searchText = ""
    @State private var searchResults: [MKMapItem] = []
    @State private var searching = false
    @State private var doneText: String?

    init(prefillName: String = "") {
        _name = State(initialValue: prefillName)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let doneText {
                        done(doneText)
                    } else if !candidates.isEmpty {
                        duplicates
                    } else {
                        form
                    }
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Suggest a track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(doneText == nil ? "Cancel" : "Done") { dismiss() }
                }
            }
        }
    }

    // MARK: Form

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Can't find your track? Tell us where it is and we'll add it after a quick check.")
                .font(.headline)
                .foregroundStyle(Color.white)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("Track name").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                TextField("e.g. Lernerville Speedway", text: $name)
                    .textInputAutocapitalization(.words)
                    .padding(12)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(pin == nil ? "Tap the track on the map" : "Pin dropped. Tap again to move it.")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(pin == nil ? Theme.accent : Theme.secondaryText)
                    Spacer()
                    Button {
                        Task { await useMyLocation() }
                    } label: {
                        if locating { ProgressView() } else { Label("I'm there", systemImage: "location.fill") }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
                    TextField("Search a town, address or track", text: $searchText)
                        .submitLabel(.search)
                        .onSubmit { Task { await search() } }
                    if searching { ProgressView() }
                }
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                if !searchResults.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(searchResults.enumerated()), id: \.offset) { _, item in
                            Button { choose(item) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name ?? "Result").font(.subheadline.weight(.semibold)).foregroundStyle(Color.white)
                                    Text(Self.address(of: item)).font(.caption).foregroundStyle(Theme.secondaryText)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                            }
                            .buttonStyle(.plain)
                            Divider().background(Theme.cardBorder)
                        }
                    }
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                MapReader { proxy in
                    Map(position: $camera) {
                        if let pin {
                            Marker("Track", coordinate: pin).tint(Theme.accent)
                        }
                    }
                    .mapStyle(.hybrid)
                    .onTapGesture { point in
                        if let coordinate = proxy.convert(point, from: .local) { pin = coordinate }
                    }
                }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(pin == nil
                     ? "Search above or zoom in until you can see the oval, then tap the middle of it."
                     : "Check the pin is on the oval. Tap the map to move it.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Anything else? (optional)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                TextField("Race night, website, length…", text: $note, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(12)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let message {
                Text(message).font(.headline).foregroundStyle(Theme.warning)
            }

            Button {
                Task { await send(TrackSuggestion(name: name, lat: pin?.latitude ?? 0, lon: pin?.longitude ?? 0, note: note)) }
            } label: {
                HStack {
                    if sending { ProgressView().tint(.black) }
                    Text("Send suggestion").font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Color.black)
            .controlSize(.large)
            .disabled(sending || pin == nil || name.trimmingCharacters(in: .whitespaces).count < 3)
        }
    }

    // MARK: Duplicates

    private var duplicates: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Is it one of these?")
                .font(.title2.weight(.heavy))
                .foregroundStyle(Color.white)
            ForEach(candidates) { c in
                VStack(alignment: .leading, spacing: 8) {
                    Text(c.name).font(.headline).foregroundStyle(Color.white)
                    Text([c.place, String(format: "%.1f mi from your pin", c.distanceMiles)].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                    if c.pending {
                        Text(c.backers == 1 ? "Already suggested by 1 racer, waiting for review." : "Already suggested by \(c.backers) racers, waiting for review.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                        Button("Yes, add my vote") {
                            Task { await send(TrackSuggestion(note: note, confirmTrackID: c.id)) }
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Text("It's already in TrackCast. Search for its name on the Tracks screen.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                        Button("Yes, that's it") {
                            doneText = "Great, \(c.name) is already in TrackCast. Search for it on the Tracks screen."
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .card()
            }
            Button {
                Task { await send(TrackSuggestion(name: name, lat: pin?.latitude ?? 0, lon: pin?.longitude ?? 0, note: note, force: true)) }
            } label: {
                Text("No, mine is a different track").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .foregroundStyle(Color.black)
            .controlSize(.large)
            .disabled(sending)
            if let message {
                Text(message).font(.headline).foregroundStyle(Theme.warning)
            }
        }
    }

    private func done(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(Theme.accent)
            Text(text)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.white)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 24)
    }

    // MARK: Actions

    /// Apple Maps search, biased to the US.
    private func search() async {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 39.5, longitude: -96.0),
                                            span: MKCoordinateSpan(latitudeDelta: 30, longitudeDelta: 60))
        do {
            let response = try await MKLocalSearch(request: request).start()
            searchResults = Array(response.mapItems.prefix(5))
            if searchResults.isEmpty { message = "No matches. Try a town name." } else { message = nil }
        } catch {
            searchResults = []
            message = "No matches. Try a town name."
        }
    }

    /// Jump the map to a search result and drop the pin there to adjust.
    private func choose(_ item: MKMapItem) {
        let coordinate = item.placemark.coordinate
        pin = coordinate
        if name.trimmingCharacters(in: .whitespaces).isEmpty, item.pointOfInterestCategory != nil, let found = item.name {
            name = found
        }
        searchResults = []
        searchText = item.name ?? searchText
        withAnimation {
            camera = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 2000, longitudinalMeters: 2000))
        }
    }

    private static func address(of item: MKMapItem) -> String {
        let p = item.placemark
        return [p.thoroughfare, p.locality, p.administrativeArea].compactMap { $0 }.joined(separator: ", ")
    }

    private func useMyLocation() async {
        locating = true
        defer { locating = false }
        do {
            let coordinate = try await LocationService(precise: true).currentLocation()
            pin = coordinate
            withAnimation {
                camera = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200))
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func send(_ suggestion: TrackSuggestion) async {
        sending = true
        message = nil
        defer { sending = false }
        do {
            switch try await APIClient().suggestTrack(suggestion) {
            case .possibleDuplicates(let found):
                candidates = found
            case .alreadyListed:
                doneText = "That track is already in TrackCast. Search for it on the Tracks screen."
            case .saved(let backers):
                candidates = []
                doneText = backers > 1
                    ? "Thanks! \(backers) racers have asked for this track. We'll check it and add it, usually within a few days."
                    : "Thanks! We'll check it and add it, usually within a few days."
            }
        } catch {
            message = error.localizedDescription
        }
    }
}
