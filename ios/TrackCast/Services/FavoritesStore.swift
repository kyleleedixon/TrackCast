import Foundation
import Observation

/// Favorite tracks, kept on the device. (Synced to the server in a later slice
/// so favorited tracks refresh more often and get post-race prompts.)
@MainActor
@Observable
final class FavoritesStore {
    private static let key = "favoriteTrackIDs"
    private(set) var ids: Set<String>

    init() {
        ids = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
    }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    func toggle(_ id: String) {
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        UserDefaults.standard.set(Array(ids).sorted(), forKey: Self.key)
    }
}
