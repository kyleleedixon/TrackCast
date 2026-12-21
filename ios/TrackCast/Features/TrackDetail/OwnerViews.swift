import SwiftUI

/// Official posts from the track's verified owner (last 18 hours), shown near the top.
struct TrackUpdatesCard: View {
    let posts: [TrackUpdates.Post]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.accent)
                Text("From the track").font(.subheadline.weight(.bold))
            }
            ForEach(posts) { post in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: post.kind.symbol)
                        .foregroundStyle(post.kind == .rainedOut ? Theme.rain : Theme.accent)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(post.kind.title).font(.headline)
                        if let message = post.message, !message.isEmpty {
                            Text(message).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                        Text(OwnerTime.text(post.createdAt)).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

enum OwnerTime {
    /// Postgres timestamps ("2026-12-21T22:05:01.123456+00:00") → "Posted 5:05 PM".
    static func text(_ iso: String) -> String {
        let trimmed = iso.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        guard let date = ISO8601DateFormatter().date(from: trimmed) else { return "" }
        return "Posted " + date.formatted(date: .omitted, time: .shortened)
    }
}

/// "I run this track": a claim the TrackCast team checks by calling the track.
struct ClaimSheet: View {
    let trackID: String
    let trackName: String
    @Environment(\.dismiss) private var dismiss
    @State private var claim: TrackClaim
    @State private var isApple = false
    @State private var checking = true
    @State private var sending = false
    @State private var message: String?
    @State private var sent = false

    init(trackID: String, trackName: String) {
        self.trackID = trackID
        self.trackName = trackName
        _claim = State(initialValue: TrackClaim(trackID: trackID))
    }

    var body: some View {
        NavigationStack {
            Form {
                if sent {
                    Section {
                        Label("Claim sent", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                        Text("We'll call the track's public phone number to confirm, usually within a few days. Once confirmed you'll see \"Post an update\" in this track's ⋯ menu.")
                    }
                } else if checking {
                    ProgressView()
                } else if !isApple {
                    Section {
                        Text("Track accounts use Sign in with Apple, so only you can post for \(trackName).")
                        AppleSignInButton { result in
                            switch result {
                            case .success: isApple = true; message = nil
                            case .failure(let error): message = error.localizedDescription
                            }
                        }
                    } footer: {
                        if let message { Text(message).foregroundStyle(Theme.warning) }
                    }
                } else {
                    form
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("I run this track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(sent ? "Done" : "Cancel") { dismiss() } }
                if isApple && !sent {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") { Task { await send() } }.disabled(!canSend || sending)
                    }
                }
            }
            .task {
                isApple = await AnonymousAuth.shared.isAppleAccount()
                checking = false
            }
        }
    }

    private var canSend: Bool {
        claim.name.trimmingCharacters(in: .whitespaces).count >= 2
            && !(claim.phone.trimmingCharacters(in: .whitespaces).isEmpty && claim.email.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    @ViewBuilder
    private var form: some View {
        Section {
            TextField("Your name", text: $claim.name).textContentType(.name)
            Picker("Your role", selection: $claim.role) {
                ForEach(ClaimRole.allCases) { Text($0.title).tag($0) }
            }
        } header: {
            Text(trackName)
        } footer: {
            Text("Verified tracks get a badge and can post official updates: racing tonight, rained out, delayed, or when the track was watered.")
        }
        Section {
            TextField("Phone", text: $claim.phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
            TextField("Email", text: $claim.email).keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Track website or Facebook page", text: $claim.website).keyboardType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        } header: {
            Text("How we can reach you")
        } footer: {
            Text("A phone or email is required. Only the TrackCast team sees these.")
        }
        Section("Anything else (optional)") {
            TextField("Note", text: $claim.note, axis: .vertical).lineLimit(2...4)
        }
        if let message {
            Section { Text(message).foregroundStyle(Theme.warning) }
        }
    }

    private func send() async {
        sending = true
        defer { sending = false }
        do {
            switch try await APIClient().claimTrack(claim) {
            case "ok": sent = true
            case "already": message = "You've already claimed this track. We'll be in touch."
            case "needs_account": isApple = false; message = "Sign in with Apple first."
            case "too_many": message = "That's the limit for today. Try again tomorrow."
            default: message = "This track isn't listed any more."
            }
        } catch {
            message = "Couldn't send. Check your connection."
        }
    }
}

/// A verified owner posts an official update.
struct OwnerPostSheet: View {
    let trackID: String
    let trackName: String
    let onPosted: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: TrackPostKind = .racingTonight
    @State private var text = ""
    @State private var sending = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Update", selection: $kind) {
                        ForEach(TrackPostKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(trackName)
                } footer: {
                    Text("Shown at the top of the track page for 18 hours.")
                }
                Section("Details (optional)") {
                    TextField("e.g. Hot laps 6:30, watered at 4 PM", text: $text, axis: .vertical).lineLimit(2...4)
                }
                if let message { Section { Text(message).foregroundStyle(Theme.warning) } }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Post an update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") { Task { await post() } }.disabled(sending)
                }
            }
        }
    }

    private func post() async {
        sending = true
        defer { sending = false }
        do {
            switch try await APIClient().postTrackUpdate(trackID: trackID, kind: kind, message: String(text.prefix(200))) {
            case "ok": onPosted(); dismiss()
            case "too_many": message = "That's 10 updates today, the daily limit."
            default: message = "Only the track's verified account can post."
            }
        } catch {
            message = "Couldn't post. Check your connection."
        }
    }
}
