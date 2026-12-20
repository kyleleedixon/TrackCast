import Foundation

/// Values injected at build time from Config/App.xcconfig through Info.plist.
enum AppConfig {
    static var supabaseURL: URL? {
        guard let ref = info("TCSupabaseProjectRef") else { return nil }
        return URL(string: "https://\(ref).supabase.co")
    }

    /// The Supabase publishable (anon) key. Public by design; RLS protects data.
    static var supabaseKey: String? { info("TCSupabaseKey") }

    static var seedTrackID: String {
        info("TCSeedTrackID") ?? "00000000-0000-0000-0000-000000000001"
    }

    static var isBackendConfigured: Bool {
        supabaseURL != nil && supabaseKey != nil
    }

    private static func info(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.hasPrefix("$(") { return nil }
        return trimmed
    }
}
