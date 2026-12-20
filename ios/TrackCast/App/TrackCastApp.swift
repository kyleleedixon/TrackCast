import SwiftUI

@main
struct TrackCastApp: App {
    @State private var favorites = FavoritesStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(favorites)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @State private var showAbout = false

    var body: some View {
        NavigationStack {
            TrackListView()
                .navigationDestination(for: TrackSummary.self) { track in
                    TrackDetailView(trackID: track.id)
                }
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
