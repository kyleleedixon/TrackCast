import Foundation

/// Unit conversions and display strings. The server sends metric; racers read °F, mph and inches.
enum Fmt {
    static func tempF(_ celsius: Double) -> String {
        "\(Int((celsius * 9 / 5 + 32).rounded()))°"
    }

    static func mph(_ metersPerSecond: Double) -> String {
        "\(Int((metersPerSecond * 2.23694).rounded()))"
    }

    static func inches(_ mm: Double) -> String {
        let inches = mm / 25.4
        if inches == 0 { return "0\"" }
        if inches < 0.01 { return "trace" }
        return String(format: "%.2f\"", inches)
    }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "–" }
        return "\(Int(value.rounded()))%"
    }

    /// "18:00" or "2026-12-19T18:00" → "6 PM"; "17:14" → "5:14 PM".
    static func clock(_ text: String) -> String {
        let timePart = text.count > 5 ? String(text.suffix(5)) : text
        let pieces = timePart.split(separator: ":")
        guard pieces.count == 2, let h = Int(pieces[0]), let m = Int(pieces[1]) else { return text }
        let suffix = h >= 12 ? "PM" : "AM"
        let h12 = h % 12 == 0 ? 12 : h % 12
        return m == 0 ? "\(h12) \(suffix)" : String(format: "%d:%02d %@", h12, m, suffix)
    }

    /// "2026-12-19" → "Dec 19".
    static func shortDate(_ ymd: String) -> String {
        let parts = ymd.split(separator: "-")
        guard parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]), (1...12).contains(month) else {
            return ymd
        }
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return "\(names[month - 1]) \(day)"
    }

    static func weekdayLong(_ short: String) -> String {
        let map = ["Mon": "Monday", "Tue": "Tuesday", "Wed": "Wednesday", "Thu": "Thursday",
                   "Fri": "Friday", "Sat": "Saturday", "Sun": "Sunday"]
        return map[short] ?? short
    }

    /// "2026-12-19" → "Saturday" (calendar date, no time zone shift).
    static func weekdayName(_ ymd: String) -> String {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return ymd }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // Without a locale the calendar falls back to short names ("Sat"); the app is English.
        calendar.locale = Locale(identifier: "en_US")
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return ymd }
        return calendar.weekdaySymbols[calendar.component(.weekday, from: date) - 1]
    }

    /// ISO-8601 instant → "3:05 PM" in the device's time zone.
    static func updatedTime(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else { return "" }
        let out = DateFormatter()
        out.dateStyle = .none
        out.timeStyle = .short
        return out.string(from: date)
    }
}
