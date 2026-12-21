import XCTest
@testable import TrackCast

final class ForecastDecodingTests: XCTestCase {
    func testBundledSampleDecodes() throws {
        let payload = try APIClient.loadSample()
        XCTAssertEqual(payload.evenings.count, 7)
        XCTAssertEqual(payload.track.name, "Eldora Speedway")
        XCTAssertTrue(payload.evenings[0].isTonight)
        for evening in payload.evenings {
            XCTAssertEqual(evening.periods.map(\.key), ["early", "middle", "late"])
            XCTAssertEqual(evening.rain72h.hourly.count, 72)
            XCTAssertEqual(evening.hourly.count, 6, "6 PM through 11 PM")
            if evening.rainRisk {
                XCTAssertTrue(evening.periods.allSatisfy { $0.label == nil })
            } else {
                XCTAssertTrue(evening.periods.allSatisfy { $0.label != nil })
            }
        }
    }

    func testUnknownFieldsAreIgnoredAndNullsDecode() throws {
        let json = """
        {"payloadVersion":1,"modelVersion":"rules-1.0.0","computedAt":"2026-12-19T20:05:00.000Z",
         "track":{"id":"x","name":"T","city":null,"state":null,"lat":1,"lon":2,"status":"verified","clayPct":null,"timezone":"America/Chicago"},
         "sources":{"forecast":"open_meteo","rain":"open_meteo","soil":null},
         "evenings":[],"stale":true,"somethingNew":42}
        """
        let payload = try APIClient.decode(Data(json.utf8))
        XCTAssertEqual(payload.stale, true)
        XCTAssertEqual(payload.track.place, "")
    }
}

final class DayOrderTests: XCTestCase {
    private func evening(_ date: String, _ weekday: String, tonight: Bool = false) -> Evening {
        let json = """
        {"date":"\(date)","weekday":"\(weekday)","leadDays":0,"isTonight":\(tonight),"sunset":"20:45",
         "predictionId":null,"rainRisk":false,"rainRiskDetail":null,
         "periods":[{"key":"early","label":"tacky","moisture":0.6}],
         "comeback":false,"confidence":"high","confidenceReasons":[],"summary":"","notes":[],
         "rain72h":{"totalMm":0,"hourly":[],"days":[]},"hourly":[]}
        """
        return try! JSONDecoder().decode(Evening.self, from: Data(json.utf8))
    }

    func testWeekendFirstThenRestInDateOrder_startingTuesday() {
        let week = [
            evening("2026-07-14", "Tue", tonight: true), evening("2026-07-15", "Wed"), evening("2026-07-16", "Thu"),
            evening("2026-07-17", "Fri"), evening("2026-07-18", "Sat"), evening("2026-07-19", "Sun"),
            evening("2026-07-20", "Mon"),
        ]
        let ordered = DayOrder.ordered(week.shuffled()).map(\.weekday)
        XCTAssertEqual(ordered, ["Fri", "Sat", "Sun", "Tue", "Wed", "Thu", "Mon"])
        XCTAssertEqual(DayOrder.weekendCount(week), 3)
    }

    func testStartingSaturday() {
        let week = [
            evening("2026-07-18", "Sat", tonight: true), evening("2026-07-19", "Sun"), evening("2026-07-20", "Mon"),
            evening("2026-07-21", "Tue"), evening("2026-07-22", "Wed"), evening("2026-07-23", "Thu"),
            evening("2026-07-24", "Fri"),
        ]
        XCTAssertEqual(DayOrder.ordered(week).map(\.weekday), ["Sat", "Sun", "Fri", "Mon", "Tue", "Wed", "Thu"])
    }
}

final class FormatterTests: XCTestCase {
    func testClock() {
        XCTAssertEqual(Fmt.clock("2026-12-19T18:00"), "6 PM")
        XCTAssertEqual(Fmt.clock("17:14"), "5:14 PM")
        XCTAssertEqual(Fmt.clock("00:00"), "12 AM")
    }

    func testUnits() {
        XCTAssertEqual(Fmt.tempF(0), "32°")
        XCTAssertEqual(Fmt.inches(25.4), "1.00\"")
        XCTAssertEqual(Fmt.inches(0), "0\"")
        XCTAssertEqual(Fmt.mph(10), "22")
        XCTAssertEqual(Fmt.shortDate("2026-12-19"), "Dec 19")
    }
}

final class ConditionLabelTests: XCTestCase {
    func testFourConditionsInOrder() {
        XCTAssertEqual(ConditionLabel.allCases.map(\.title), ["Heavy", "Tacky", "Slick", "Black"])
        XCTAssertEqual(ConditionLabel.allCases.map(\.rawValue), ["heavy", "tacky", "slick", "black"])
    }

    func testDrySlickIsGone() throws {
        XCTAssertNil(ConditionLabel(rawValue: "dry_slick"))
        let label = try JSONDecoder().decode(ConditionLabel.self, from: Data("\"black\"".utf8))
        XCTAssertEqual(label, .black)
    }

    func testRubberRiskDecodes() throws {
        let payload = try APIClient.loadSample()
        for evening in payload.evenings where !evening.rainRisk {
            XCTAssertNotNil(evening.rubberRisk)
            XCTAssertTrue(["low", "medium", "high"].contains(evening.rubberRisk ?? ""))
        }
    }
}

final class LiveSummaryTests: XCTestCase {
    private func summary(_ h: Int, _ t: Int, _ s: Int, _ b: Int, lastHour: Int? = nil) -> LiveSummary {
        let total = h + t + s + b
        return LiveSummary(total2h: total, total1h: lastHour ?? total, onSite2h: 0,
                           heavy: h, tacky: t, slick: s, black: b, latestAt: nil)
    }

    func testHeadlines() {
        XCTAssertEqual(LiveSummary.empty.headline, "No reports in the last 2 hours.")
        XCTAssertEqual(summary(0, 1, 0, 0).headline, "1 report in the last hour: Tacky")
        XCTAssertEqual(summary(0, 4, 2, 0).headline, "6 reports in the last hour: mostly Tacky")
        XCTAssertEqual(summary(0, 0, 3, 0, lastHour: 1).headline, "3 reports in the last 2 hours: all Slick")
        XCTAssertEqual(summary(1, 2, 2, 0).headline, "5 reports in the last hour: mixed, Tacky and Slick")
    }
}

final class PostRaceTests: XCTestCase {
    func testWeekdayName() {
        XCTAssertEqual(Fmt.weekdayName("2026-12-19"), "Saturday")
        XCTAssertEqual(Fmt.weekdayName("2026-12-21"), "Monday")
    }

    func testVerdictsAreSpelledOut() {
        XCTAssertEqual(ForecastVerdict.allCases.map(\.title), ["Spot on", "Too wet", "Too dry"])
        XCTAssertEqual(ForecastVerdict.tooWet.detail, "We called it wetter than it was")
    }
}

final class ProfileTests: XCTestCase {
    func testDecodesMyProfile() throws {
        let json = """
        {"display_name": null, "season": 2026, "season_points": 24, "total_points": 30, "rank": 3,
         "tracks_visited": 2, "states_visited": 1, "onsite_reports": 4,
         "badges": [{"id": "tracks5", "title": "5 tracks", "goal": 5, "progress": 2},
                    {"id": "rookie", "title": "First report from the pits", "goal": 1, "progress": 4}]}
        """
        let profile = try JSONDecoder().decode(MyProfile.self, from: Data(json.utf8))
        XCTAssertNil(profile.displayName)
        XCTAssertEqual(profile.rank, 3)
        XCTAssertEqual(profile.badges[0].fraction, 0.4, accuracy: 0.001)
        XCTAssertFalse(profile.badges[0].earned)
        XCTAssertTrue(profile.badges[1].earned)
        XCTAssertEqual(profile.badges[1].fraction, 1)
    }

    func testDecodesTrackUpdatesAndTime() throws {
        let json = """
        {"verified_owner": true, "i_am_owner": false,
         "posts": [{"kind": "rained_out", "message": "See you next week", "created_at": "2026-12-21T22:05:01.123456+00:00"}]}
        """
        let updates = try JSONDecoder().decode(TrackUpdates.self, from: Data(json.utf8))
        XCTAssertTrue(updates.verifiedOwner)
        XCTAssertEqual(updates.posts.first?.kind, .rainedOut)
        XCTAssertTrue(OwnerTime.text(updates.posts[0].createdAt).hasPrefix("Posted "))
    }

    func testDecodesLeaderboard() throws {
        let json = #"[{"rank": 1, "display_name": "Dirt Dan", "points": 42, "tracks": 3, "is_me": true}]"#
        let rows = try JSONDecoder().decode([LeaderboardRow].self, from: Data(json.utf8))
        XCTAssertEqual(rows.first?.points, 42)
        XCTAssertTrue(rows.first?.isMe ?? false)
    }
}
