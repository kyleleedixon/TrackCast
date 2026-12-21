import AuthenticationServices
import SwiftUI

/// Points, badges and leaderboard. Racers stay anonymous unless they pick a
/// name; Sign in with Apple is optional and only keeps the profile across phones.
struct ProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profile: MyProfile?
    @State private var isApple = false
    @State private var loading = true
    @State private var nameDraft = ""
    @State private var editingName = false
    @State private var message: String?
    @State private var busy = false
    @State private var confirmDelete = false
    @State private var confirmLeave = false
    private let api = APIClient()

    var body: some View {
        NavigationStack {
            List {
                if loading && profile == nil {
                    HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
                } else {
                    summarySection
                    if profile?.displayName == nil || editingName { joinSection }
                    badgesSection
                    Section {
                        NavigationLink { LeaderboardView() } label: {
                            Label("Leaderboard", systemImage: "trophy.fill")
                        }
                    }
                    howPointsWork
                    accountSection
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Your profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .task { await load() }
            .confirmationDialog("Delete everything TrackCast has from you?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete my data", role: .destructive) { Task { await deleteAll() } }
            } message: {
                Text("Your reports, points, badges, name and any track claim are removed for good.")
            }
            .confirmationDialog("Leave the leaderboard?", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave", role: .destructive) { Task { await leave() } }
            } message: {
                Text("Your name comes off the leaderboard. Your reports and points stay, anonymously.")
            }
        }
    }

    // MARK: Sections

    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(profile?.displayName ?? "Not on the leaderboard yet")
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(profile?.displayName == nil ? Theme.secondaryText : .white)
                HStack(spacing: 0) {
                    stat("\(profile?.seasonPoints ?? 0)", "\(String(profile?.season ?? 0)) points")
                    stat(profile?.rank.map { "#\($0)" } ?? "–", "Rank")
                    stat("\(profile?.tracksVisited ?? 0)", "Tracks")
                    stat("\(profile?.statesVisited ?? 0)", "States")
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(Theme.warning)
                }
            }
            .padding(.vertical, 4)
            if profile?.displayName != nil && !editingName {
                Button("Change name") { nameDraft = profile?.displayName ?? ""; editingName = true }
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.bold)).foregroundStyle(Theme.accent)
            Text(label).font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private var joinSection: some View {
        Section {
            TextField("Display name", text: $nameDraft)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { Task { await saveName() } }
            Button {
                Task { await saveName() }
            } label: {
                HStack {
                    Text(profile?.displayName == nil ? "Join the leaderboard" : "Save name").font(.headline)
                    Spacer()
                    if busy { ProgressView() }
                }
            }
            .disabled(busy || nameDraft.trimmingCharacters(in: .whitespaces).count < 3)
        } header: {
            Text(profile?.displayName == nil ? "Join the leaderboard" : "Change name")
        } footer: {
            Text("3 to 20 letters or numbers. Other racers see this name; keep it clean. Points you've already earned count.")
        }
    }

    private var badgesSection: some View {
        Section("Badges") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 14) {
                ForEach(profile?.badges ?? []) { badge in
                    VStack(spacing: 6) {
                        ZStack {
                            Circle().stroke(Theme.cardBorder, lineWidth: 4)
                            Circle().trim(from: 0, to: badge.fraction)
                                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Image(systemName: badge.symbol)
                                .font(.title3)
                                .foregroundStyle(badge.earned ? Theme.accent : Theme.secondaryText)
                        }
                        .frame(width: 52, height: 52)
                        Text(badge.title)
                            .font(.caption2.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(badge.earned ? .white : Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if !badge.earned {
                            Text("\(min(badge.progress, badge.goal))/\(badge.goal)")
                                .font(.caption2).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var howPointsWork: some View {
        Section {
            DisclosureGroup("How points work") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Only reports from the pits earn points (we check you're at the track; your location is never shared).")
                    Text("• 1 point for each report from the pits")
                    Text("• +10 when it matches what other racers there reported within 30 minutes, +3 if it's one step off")
                    Text("• 2 points for a post-race report after reporting from the pits")
                    Text("• 5 points when a track you suggested is added, 2 when a problem you reported is fixed")
                    Text("Reports are scored the morning after, so a night's points show up the next day. The leaderboard resets each season.")
                        .foregroundStyle(Theme.secondaryText)
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }
        }
    }

    private var accountSection: some View {
        Section {
            if isApple {
                Label("Signed in with Apple", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(Theme.accent)
            } else {
                AppleSignInButton { result in
                    switch result {
                    case .success: Task { await load() }
                    case .failure(let error): message = error.localizedDescription
                    }
                }
            }
            if profile?.displayName != nil {
                Button("Leave the leaderboard") { confirmLeave = true }
            }
            Button("Delete my data", role: .destructive) { confirmDelete = true }
        } header: {
            Text("Account")
        } footer: {
            Text(isApple
                 ? "Your points and badges are tied to your Apple ID, so they follow you to a new phone."
                 : "Optional. Sign in with Apple to keep your points and badges if you change phones. We only get an ID from Apple, never your contacts.")
        }
    }

    // MARK: Actions

    private func load() async {
        loading = true
        defer { loading = false }
        isApple = await AnonymousAuth.shared.isAppleAccount()
        do {
            profile = try await api.fetchMyProfile()
            message = nil
        } catch {
            message = "Couldn't load your profile. Pull down to try again."
        }
    }

    private func saveName() async {
        busy = true
        defer { busy = false }
        do {
            switch try await api.setDisplayName(nameDraft) {
            case "ok": editingName = false; message = nil; await load()
            case "taken": message = "That name is taken. Try another."
            case "blocked": message = "Please pick a different name."
            default: message = "Use 3 to 20 letters, numbers, spaces, dots or dashes."
            }
        } catch {
            message = "Couldn't save. Check your connection."
        }
    }

    private func leave() async {
        do { try await api.leaveLeaderboard(); await load() } catch { message = "Couldn't update. Try again." }
    }

    private func deleteAll() async {
        do {
            try await api.deleteMyData()
            dismiss()
        } catch {
            message = "Couldn't delete right now. Try again."
        }
    }
}

/// Season leaderboard of racers who picked a name.
struct LeaderboardView: View {
    @State private var rows: [LeaderboardRow] = []
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        List {
            if !loading && rows.isEmpty {
                Text(failed ? "Couldn't load the leaderboard." : "No one's on the board yet this season. Report from the pits to be first.")
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    Text("\(row.rank)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(row.rank <= 3 ? Theme.accent : Theme.secondaryText)
                        .frame(width: 32, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.displayName + (row.isMe ? " (you)" : "")).font(.headline)
                        Text("\(row.tracks) track\(row.tracks == 1 ? "" : "s")")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Text("\(row.points)").font(.headline.monospacedDigit())
                }
                .listRowBackground(row.isMe ? Theme.accent.opacity(0.15) : Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Leaderboard")
        .overlay { if loading && rows.isEmpty { ProgressView() } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { rows = try await APIClient().fetchLeaderboard(); failed = false } catch { failed = true }
    }
}

/// Apple's button, wired to TrackCast's sign-in (keeps this phone's anonymous history).
struct AppleSignInButton: View {
    let onDone: (Result<Void, Error>) -> Void
    @State private var nonce = AnonymousAuth.makeNonce()

    var body: some View {
        SignInWithAppleButton(.signIn) { request in
            nonce = AnonymousAuth.makeNonce()
            request.requestedScopes = []
            request.nonce = nonce.hashed
        } onCompletion: { result in
            switch result {
            case .failure(let error):
                if (error as? ASAuthorizationError)?.code == .canceled { return }
                onDone(.failure(error))
            case .success(let auth):
                guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                      let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                    onDone(.failure(APIError.message("Apple didn't return a sign-in token.")))
                    return
                }
                let raw = nonce.raw
                Task {
                    do {
                        try await AnonymousAuth.shared.signInWithApple(idToken: token, rawNonce: raw)
                        onDone(.success(()))
                    } catch {
                        onDone(.failure(error))
                    }
                }
            }
        }
        .signInWithAppleButtonStyle(.white)
        .frame(height: 46)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }
}
