import XCTest
@testable import Timelet

final class DurationParserTests: XCTestCase {
    func testDurations() {
        let cases: [(String, TimeInterval?)] = [
            ("45m", 2700), ("1h30", 5400), ("1h30m", 5400), ("1h", 3600), ("1.5h", 5400), ("1,5h", 5400),
            ("2h 10m", 7800), ("90", 5400), ("90 min", 5400), ("2 hours", 7200), ("", nil), ("abc", nil),
            ("0", nil), ("h", nil), ("1hx", nil),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(DurationParser.seconds(from: input), expected, input)
        }
    }

    func testTimesOfDay() {
        XCTAssertEqual(DurationParser.timeOfDay(from: "9"), 540)
        XCTAssertEqual(DurationParser.timeOfDay(from: "9:30"), 570)
        XCTAssertEqual(DurationParser.timeOfDay(from: "14h"), 840)
        XCTAssertEqual(DurationParser.timeOfDay(from: "09h15"), 555)
        XCTAssertEqual(DurationParser.timeOfDay(from: "2pm"), 840)
        XCTAssertEqual(DurationParser.timeOfDay(from: "12am"), 0)
        XCTAssertEqual(DurationParser.timeOfDay(from: "12pm"), 720)
        XCTAssertNil(DurationParser.timeOfDay(from: "25:00"))
        XCTAssertNil(DurationParser.timeOfDay(from: "9:75"))
    }

    func testRanges() {
        XCTAssertEqual(DurationParser.timeRange(from: "9-10:30")?.start, 540)
        XCTAssertEqual(DurationParser.timeRange(from: "9-10:30")?.end, 630)
        XCTAssertEqual(DurationParser.timeRange(from: "9:00 – 10:30")?.end, 630)
        XCTAssertEqual(DurationParser.timeRange(from: "14h-15h30")?.end, 930)
        XCTAssertEqual(DurationParser.timeRange(from: "2-3pm")?.start, 840) // pm carries over
        XCTAssertEqual(DurationParser.timeRange(from: "2pm to 3:15pm")?.end, 915)
        XCTAssertEqual(DurationParser.timeRange(from: "23:00-1:00")?.end, 25 * 60) // crosses midnight
        XCTAssertNil(DurationParser.timeRange(from: "45m"))
        XCTAssertNil(DurationParser.timeRange(from: "1-23")) // 22h is not a work block
    }
}

final class EntryParserTests: XCTestCase {
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 15, minute: 0))!

    func testLabels() {
        XCTAssertEqual(EntryParser.splitLabel("Timelet: Electron refactor").project, "Timelet")
        XCTAssertEqual(EntryParser.splitLabel("Timelet:Electron refactor").activity, "Electron refactor")
        XCTAssertEqual(EntryParser.splitLabel("Lunch").project, EntryParser.defaultProject)
        XCTAssertEqual(EntryParser.splitLabel(":x").project, EntryParser.defaultProject)
        XCTAssertEqual(EntryParser.splitLabel("A:").activity, "Untitled")
        XCTAssertEqual(EntryParser.splitLabel("A: b: c").activity, "b: c")
    }

    func testAgo() {
        let p = EntryParser.checkIn("Timelet: Review 20m ago", now: now)
        XCTAssertEqual(p.label, "Timelet:Review")
        XCTAssertEqual(p.start, now.addingTimeInterval(-1200))
        XCTAssertEqual(EntryParser.checkIn("Standup 1h 15m ago", now: now).start, now.addingTimeInterval(-4500))
    }

    func testSince() {
        let p = EntryParser.checkIn("Client-X: Bug since 14:30", now: now)
        XCTAssertEqual(p.activity, "Bug")
        XCTAssertEqual(p.start, now.addingTimeInterval(-1800))
        XCTAssertEqual(EntryParser.checkIn("Standup @9", now: now).start, now.addingTimeInterval(-6 * 3600))
    }

    func testRejectsFutureAndTooOld() {
        XCTAssertNil(EntryParser.checkIn("Plan since 16:00", now: now).start)
        XCTAssertNil(EntryParser.checkIn("Plan 20h ago", now: now).start)
        // Not a modifier, just part of the name.
        XCTAssertEqual(EntryParser.checkIn("Meeting with 2 people", now: now).activity, "Meeting with 2 people")
    }
}

final class RankingTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    lazy var tasks = [
        TaskSuggestion(project: "Timelet", activity: "Electron refactor", colorHex: "", lastUsed: now.addingTimeInterval(-60), uses: 10),
        TaskSuggestion(project: "Timelet", activity: "Design mockups", colorHex: "", lastUsed: now.addingTimeInterval(-7200), uses: 3),
        TaskSuggestion(project: "Client-X", activity: "Auth token bugfix", colorHex: "", lastUsed: now.addingTimeInterval(-3600), uses: 2),
        TaskSuggestion(project: "Learning", activity: "Rust ownership", colorHex: "", lastUsed: now.addingTimeInterval(-86400), uses: 1),
    ]

    func testEmptyQueryIsMostRecentFirst() {
        XCTAssertEqual(Ranking.rank(tasks, query: "").map(\.activity), ["Electron refactor", "Auth token bugfix", "Design mockups", "Rust ownership"])
    }

    func testPrefixBeatsSubstringBeatsFuzzy() {
        XCTAssertEqual(Ranking.rank(tasks, query: "des").first?.activity, "Design mockups")
        XCTAssertEqual(Ranking.rank(tasks, query: "auth").first?.activity, "Auth token bugfix")
        XCTAssertEqual(Ranking.rank(tasks, query: "token").first?.activity, "Auth token bugfix") // word prefix
        XCTAssertEqual(Ranking.rank(tasks, query: "tlelec").first?.activity, "Electron refactor") // fuzzy
        XCTAssertTrue(Ranking.rank(tasks, query: "zzz").isEmpty)
    }

    func testProjectScopedQuery() {
        XCTAssertEqual(Ranking.rank(tasks, query: "timelet: d").map(\.activity), ["Design mockups"])
        XCTAssertEqual(Ranking.rank(tasks, query: "Timelet:").count, 2)
    }

    func testStrongMatchOnlyForPrefixes() {
        XCTAssertTrue(Ranking.isStrongMatch(tasks[0], query: "Timelet: Ele"))
        XCTAssertTrue(Ranking.isStrongMatch(tasks[0], query: "elec"))
        XCTAssertFalse(Ranking.isStrongMatch(tasks[0], query: "Timelet: New feature"))
        XCTAssertFalse(Ranking.isStrongMatch(tasks[0], query: "refactor"))
    }

    func testFormats() {
        XCTAssertEqual(Format.stopwatch(252), "04:12")
        XCTAssertEqual(Format.stopwatch(4335), "1:12:15")
        XCTAssertEqual(Format.stopwatchCompact(4335), "1:12")
        XCTAssertEqual(Format.duration(5400), "1h 30m")
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-30), now: now), "just now")
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-600), now: now), "10m ago")
    }
}

final class LeadingDayTests: XCTestCase {
    /// Thursday 5 Nov 2026, 15:00.
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 5, hour: 15))!
    private func day(_ d: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: d))! }

    func testDayWords() {
        XCTAssertEqual(EntryParser.leadingDay("yesterday 9-10", now: now)?.day, day(4))
        XCTAssertEqual(EntryParser.leadingDay("yesterday 9-10", now: now)?.rest, "9-10")
        XCTAssertEqual(EntryParser.leadingDay("today 45m", now: now)?.day, day(5))
        XCTAssertEqual(EntryParser.leadingDay("Yesterday", now: now)?.rest, "")
    }

    func testWeekdaysMeanTheLatestOccurrence() {
        XCTAssertEqual(EntryParser.leadingDay("mon 2pm to 3pm", now: now)?.day, day(2))
        XCTAssertEqual(EntryParser.leadingDay("Monday 9", now: now)?.day, day(2))
        XCTAssertEqual(EntryParser.leadingDay("thu 9-10", now: now)?.day, day(5))   // today
        XCTAssertEqual(EntryParser.leadingDay("fri. 9-10", now: now)?.day,
                       Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 30)))
    }

    func testOtherTextIsNotADay() {
        XCTAssertNil(EntryParser.leadingDay("45m", now: now))
        XCTAssertNil(EntryParser.leadingDay("9-10", now: now))
        XCTAssertNil(EntryParser.leadingDay("mo 9-10", now: now))
        XCTAssertNil(EntryParser.leadingDay("2pm to 3pm", now: now))
    }
}

final class TimelineDragTests: XCTestCase {
    let nine = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 9))!
    func t(_ minutes: Double) -> Date { nine.addingTimeInterval(minutes * 60) }

    func testEdgesSnapToFiveMinutes() {
        let drag = TimelineDrag(mode: .end, start: t(0), end: t(60), lower: t(-30), upper: t(120))
        XCTAssertEqual(drag.proposal(delta: 7 * 60).end, t(65))
        XCTAssertEqual(drag.proposal(delta: 8 * 60).end, t(70))
        XCTAssertEqual(drag.proposal(delta: 0).start, t(0))
    }

    func testEdgesStopAtNeighboursAndKeepAMinute() {
        let start = TimelineDrag(mode: .start, start: t(0), end: t(60), lower: t(-12), upper: t(120))
        XCTAssertEqual(start.proposal(delta: -3600).start, t(-12))
        XCTAssertEqual(start.proposal(delta: 3 * 3600).start, t(59))
        let end = TimelineDrag(mode: .end, start: t(0), end: t(60), lower: t(-12), upper: t(83))
        XCTAssertEqual(end.proposal(delta: 3600).end, t(83))
        XCTAssertEqual(end.proposal(delta: -3 * 3600).end, t(1))
    }

    func testMoveKeepsTheLengthInsideTheSlot() {
        let drag = TimelineDrag(mode: .move, start: t(0), end: t(30), lower: t(-20), upper: t(45))
        XCTAssertEqual(drag.proposal(delta: 10 * 60), DateInterval(start: t(10), duration: 1800))
        XCTAssertEqual(drag.proposal(delta: 3600), DateInterval(start: t(15), duration: 1800))
        XCTAssertEqual(drag.proposal(delta: -3600), DateInterval(start: t(-20), duration: 1800))
    }
}

final class LinkAndIntervalTests: XCTestCase {
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 16))!

    func testLinks() {
        XCTAssertEqual(TimeletURL.parse(URL(string: "timelet://track?task=Client-X:%20Review%20since%2014:00")!), .track("Client-X: Review since 14:00"))
        XCTAssertEqual(TimeletURL.parse(URL(string: "timelet-debug://pause")!), .pause)
        XCTAssertEqual(TimeletURL.parse(URL(string: "timelet://add?task=A:%20b&when=9-10")!), .add(task: "A: b", when: "9-10"))
        XCTAssertEqual(TimeletURL.parse(URL(string: "timelet://")!), .open)
        XCTAssertNil(TimeletURL.parse(URL(string: "timelet://track")!), "a task is required")
        XCTAssertNil(TimeletURL.parse(URL(string: "timelet://delete-everything")!))
        XCTAssertNil(TimeletURL.parse(URL(string: "https://track?task=x")!))
    }

    func testAddIntervals() {
        let day = Calendar.current.startOfDay(for: now)
        func parse(_ text: String) -> DateInterval? {
            AddEntryInterval.parse(text, day: now, now: now, endToday: now, startOn: { $0.addingTimeInterval(9 * 3600) })
        }
        XCTAssertEqual(parse("9-10:30"), DateInterval(start: day.addingTimeInterval(9 * 3600), end: day.addingTimeInterval(10.5 * 3600)))
        XCTAssertEqual(parse("45m"), DateInterval(start: now.addingTimeInterval(-2700), end: now))
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: day)!
        XCTAssertEqual(parse("yesterday 1h"), DateInterval(start: yesterday.addingTimeInterval(9 * 3600), duration: 3600))
        XCTAssertNil(parse("soon"))
    }

    func testFrenchWords() {
        let day = Calendar.current.startOfDay(for: now)
        func parse(_ text: String) -> DateInterval? {
            AddEntryInterval.parse(text, day: now, now: now, endToday: now, startOn: { $0.addingTimeInterval(9 * 3600) })
        }
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: day)!
        XCTAssertEqual(parse("hier de 14h à 15h30"), DateInterval(start: yesterday.addingTimeInterval(14 * 3600), end: yesterday.addingTimeInterval(15.5 * 3600)))
        XCTAssertEqual(parse("aujourd’hui 2 heures"), DateInterval(start: now.addingTimeInterval(-7200), end: now))
        // 2026-10-28 is a Wednesday: "lun." is the 26th.
        XCTAssertEqual(parse("lun. 9h-10h")?.start, day.addingTimeInterval(-2 * 86400 + 9 * 3600))
        XCTAssertEqual(parse("mer 1h")?.start, now.addingTimeInterval(-3600))

        let ago = EntryParser.checkIn("Client-X : Correctif il y a 20 min", now: now)
        XCTAssertEqual(ago.label, "Client-X:Correctif")
        XCTAssertEqual(ago.start, now.addingTimeInterval(-1200))
        XCTAssertEqual(EntryParser.checkIn("Réunion depuis 14h30", now: now).start, now.addingTimeInterval(-5400))
        XCTAssertEqual(EntryParser.checkIn("Réunion depuis 9h", now: now).start, now.addingTimeInterval(-7 * 3600))
        XCTAssertEqual(EntryParser.checkIn("Il y a un bug", now: now).activity, "Il y a un bug")
    }
}
