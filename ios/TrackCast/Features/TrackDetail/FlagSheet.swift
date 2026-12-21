import SwiftUI

/// "Report a problem" with a track's listing (not its conditions).
struct FlagSheet: View {
    let trackID: String
    let trackName: String

    @Environment(\.dismiss) private var dismiss
    @State private var kind: FlagKind?
    @State private var note = ""
    @State private var sending = false
    @State private var message: String?
    @State private var done = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if done {
                        Label("Thanks! We'll take a look.", systemImage: "checkmark.circle.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.top, 24)
                    } else {
                        Text("What's wrong with \(trackName)?")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(FlagKind.allCases) { option in
                            Button { kind = option } label: {
                                HStack {
                                    Text(option.title).font(.headline).foregroundStyle(Color.white)
                                    Spacer()
                                    Image(systemName: kind == option ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(kind == option ? Theme.accent : Theme.secondaryText)
                                        .font(.title3)
                                }
                                .padding(16)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(kind == option ? .isSelected : [])
                        }
                        TextField(kind == .other ? "Tell us what's wrong" : "Details (optional)", text: $note, axis: .vertical)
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
                                Text("Send").font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .foregroundStyle(Color.black)
                        .controlSize(.large)
                        .disabled(sending || kind == nil || (kind == .other && note.trimmingCharacters(in: .whitespaces).isEmpty))
                    }
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Report a problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(done ? "Done" : "Cancel") { dismiss() } }
            }
        }
    }

    private func send() async {
        guard let kind else { return }
        sending = true
        message = nil
        defer { sending = false }
        do {
            try await APIClient().flagTrack(trackID: trackID, kind: kind, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
            done = true
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}
