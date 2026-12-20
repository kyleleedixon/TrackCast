import SwiftUI

@main
struct TrackCastApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @State private var showAbout = false

    var body: some View {
        NavigationStack {
            TrackDetailView(trackID: AppConfig.seedTrackID)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showAbout = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.title3)
                        }
                        .accessibilityLabel("About TrackCast")
                    }
                }
        }
        .sheet(isPresented: $showAbout) {
            NavigationStack {
                AboutView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showAbout = false }
                        }
                    }
            }
        }
    }
}
