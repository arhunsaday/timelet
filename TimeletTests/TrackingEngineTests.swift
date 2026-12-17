import SwiftData
import XCTest
@testable import Timelet

/// Drives `TrackingEngine` with an in-memory store, a fake clock and fake idle time.
@MainActor
final class TrackingEngineTests: XCTestCase {
    final class Clock { var now: Date; init(_ d: Date) { now = d } }

    var container: ModelContainer!
    var defaults: UserDefaults!
    var settings: AppSettings!
    var clock: Clock!
    var idle: TimeInterval = 0
    var engine: TrackingEngine!

    /// Wednesday 28 Oct 2026, 10:00.
    let start = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 10))!

    override func setUp() async throws {
        let schema = Schema([Project.self, Activity.self, Entry.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        defaults = UserDefaults(suiteName: "timelet-tests-\(UUID().uuidString)")
        settings = AppSettings(defaults: defaults)
        settings.workHoursOnly = false
        settings.askIntervalMinutes = 20
        settings.idleThresholdMinutes = 5
        clock = Clock(start)
        engine = makeEngine()
    }

    private func makeEngine() -> TrackingEngine {
        let e = TrackingEngine(context: container.mainContext, settings: settings, clock: { [unowned self] in clock.now },
                               defaults: defaults, startTimers: false)
        e.idleSeconds = { [unowned self] in idle }
        return e
    }

    private func advance(_ minutes: Double) { clock.now = clock.now.addingTimeInterval(minutes * 60) }

    private var entries: [Entry] {
        (try? container.mainContext.fetch(FetchDescriptor<Entry>(sortBy: [SortDescriptor(\.start)]))) ?? []
    }

    // MARK: Tracking

    func testSwitchingClosesThePreviousBlock() {
        engine.track("Timelet: Design")
        advance(30)
        engine.track("Client-X: Bug")
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].end, clock.now)
        XCTAssertEqual(entries[0].activity?.label, "Timelet:Design")
        XCTAssertNil(entries[1].end)
        XCTAssertEqual(engine.currentActivity?.label, "Client-X:Bug")
    }

    func testSameTaskKeepsRunningAndTakesTheNote() {
        engine.track("Timelet: Design")
        advance(10)
        engine.track("timelet:design", note: "wireframes")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].note, "wireframes")
        XCTAssertEqual(engine.elapsed, 600)
    }

    func testBackdatedSwitchEndsThePreviousTaskAtTheStart() {
        engine.track("Timelet: Design")
        advance(60)
        engine.track("Client-X: Call 20m ago")
        XCTAssertEqual(entries[0].end, clock.now.addingTimeInterval(-1200))
        XCTAssertEqual(entries[1].start, clock.now.addingTimeInterval(-1200))
    }

    func testBackdatingNeverOverlapsCompletedBlocks() {
        engine.track("A: one")
        advance(10)
        engine.stopTracking()
        advance(5)
        engine.track("B: two 30m ago") // would start before A ended
        XCTAssertEqual(entries[1].start, entries[0].end)
    }

    func testBackdatingBeforeARunningTaskReplacesIt() {
        engine.track("A: misfire")
        advance(2)
        engine.track("B: real 10m ago")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].activity?.label, "B:real")
    }

    func testPauseAndResumeMakeTwoBlocks() {
        engine.track("A: x")
        advance(15)
        engine.togglePause()
        XCTAssertTrue(engine.isPaused)
        XCTAssertNil(engine.runningEntry)
        advance(10)
        engine.togglePause()
        XCTAssertFalse(engine.isPaused)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[1].start, clock.now)
    }

    func testContinueRestartsTheLastTaskAfterStop() {
        engine.track("A: x")
        advance(5)
        engine.stopTracking()
        advance(5)
        engine.continuePrevious()
        XCTAssertEqual(engine.currentActivity?.label, "A:x")
        XCTAssertEqual(entries.count, 2)
    }

    func testNewProjectsGetUnusedColors() {
        engine.track("A: x")
        engine.track("B: y")
        let colors = Set(((try? container.mainContext.fetch(FetchDescriptor<Project>())) ?? []).map(\.colorHex))
        XCTAssertEqual(colors.count, 2)
    }

    func testUsingAnArchivedProjectUnarchivesIt() throws {
        engine.track("A: x")
        let project = try XCTUnwrap(engine.currentActivity?.project)
        engine.setProjectArchived(project, true)
        engine.track("a: y")
        XCTAssertFalse(project.isArchived)
    }

    // MARK: Entries

    func testDeleteCanBeUndoneAndRedone() throws {
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(1800), note: "n")
        engine.deleteEntry(try XCTUnwrap(entries.first))
        XCTAssertTrue(entries.isEmpty)
        XCTAssertEqual(engine.recentlyDeleted?.label, "A:x")
        engine.undo()
        XCTAssertEqual(entries.first?.note, "n")
        XCTAssertEqual(entries.first?.end, start.addingTimeInterval(1800))
        engine.redo()
        XCTAssertTrue(entries.isEmpty)
    }

    func testEditsUndoInOrder() throws {
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(1800), note: nil)
        let entry = try XCTUnwrap(entries.first)
        engine.updateEntry(entry, text: "B: y", start: start, end: start.addingTimeInterval(3600), note: "edited")
        engine.setInterval(entry, start: start.addingTimeInterval(600), end: start.addingTimeInterval(4200))
        engine.undo()
        XCTAssertEqual(entries.first?.start, start)
        XCTAssertEqual(entries.first?.activity?.label, "B:y")
        engine.undo()
        XCTAssertEqual(entries.first?.activity?.label, "A:x")
        XCTAssertEqual(entries.first?.end, start.addingTimeInterval(1800))
        XCTAssertNil(entries.first?.note)
        engine.undo()
        XCTAssertTrue(entries.isEmpty)
        XCTAssertFalse(engine.canUndo)
    }

    func testTrackingIsNotUndoable() {
        engine.track("A: x")
        advance(30)
        engine.pause()
        XCTAssertFalse(engine.canUndo)
        engine.addEntry(text: "B: y", start: start.addingTimeInterval(-3600), end: start, note: nil)
        engine.resume()
        advance(10)
        engine.undo() // removes the added block, leaves tracking alone
        XCTAssertEqual(entries.map { $0.activity?.label }, ["A:x", "A:x"])
        XCTAssertNotNil(engine.runningEntry)
    }

    func testDeletingTheRunningBlockStopsItAndUndoBringsItBackFinished() throws {
        engine.track("A: x")
        advance(30)
        engine.deleteEntry(try XCTUnwrap(engine.runningEntry))
        XCTAssertNil(engine.runningEntry)
        XCTAssertTrue(entries.isEmpty)
        engine.undo()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.end, clock.now)
        XCTAssertNil(engine.runningEntry)
    }

    func testSplitAndMergeAreInverse() throws {
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(3600), note: "n")
        engine.split(try XCTUnwrap(entries.first), at: start.addingTimeInterval(1200))
        XCTAssertEqual(entries.map(\.start), [start, start.addingTimeInterval(1200)])
        XCTAssertEqual(entries.map(\.end), [start.addingTimeInterval(1200), start.addingTimeInterval(3600)])
        XCTAssertEqual(entries.map(\.note), ["n", "n"])
        let second = entries[1]
        XCTAssertEqual(engine.mergeCandidate(before: second)?.persistentModelID, entries[0].persistentModelID)
        engine.merge(entries[0], second)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.start, start)
        XCTAssertEqual(entries.first?.end, start.addingTimeInterval(3600))
        XCTAssertEqual(entries.first?.note, "n\nn")
    }

    func testSplittingTheRunningBlockKeepsItRunning() throws {
        engine.track("A: x")
        advance(60)
        engine.split(try XCTUnwrap(engine.runningEntry), at: start.addingTimeInterval(1200))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].end, start.addingTimeInterval(1200))
        XCTAssertEqual(engine.runningEntry?.start, start.addingTimeInterval(1200))
    }

    func testMergeOnlyJoinsTheSameTask() throws {
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(600), note: nil)
        engine.addEntry(text: "A: y", start: start.addingTimeInterval(600), end: start.addingTimeInterval(1200), note: nil)
        XCTAssertNil(engine.mergeCandidate(before: entries[1]))
        engine.merge(entries[0], entries[1])
        XCTAssertEqual(entries.count, 2)
    }

    func testRenamingOntoAnExistingProjectMergesThem() throws {
        engine.addEntry(text: "Client: Bug", start: start, end: start.addingTimeInterval(600), note: nil)
        engine.addEntry(text: "client-x: Bug", start: start.addingTimeInterval(600), end: start.addingTimeInterval(1200), note: nil)
        engine.addEntry(text: "client-x: Call", start: start.addingTimeInterval(1200), end: start.addingTimeInterval(1800), note: nil)
        let projects = try container.mainContext.fetch(FetchDescriptor<Project>())
        let source = try XCTUnwrap(projects.first { $0.name == "client-x" })
        engine.renameProject(source, to: "Client")
        let after = try container.mainContext.fetch(FetchDescriptor<Project>())
        XCTAssertEqual(after.map(\.name), ["Client"])
        XCTAssertEqual(Set(after[0].activities.map(\.name)), ["Bug", "Call"])
        XCTAssertEqual(after[0].activities.first { $0.name == "Bug" }?.entries.count, 2)
        XCTAssertFalse(engine.canUndo, "a merge clears the history instead of half-undoing")
    }

    func testProjectPropertiesUndo() throws {
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(600), note: nil)
        let project = try XCTUnwrap(entries.first?.activity?.project)
        let color = project.colorHex
        engine.renameProject(project, to: "B")
        engine.setProjectColor(project, hex: "000000")
        engine.undo()
        XCTAssertEqual(project.colorHex, color)
        engine.undo()
        XCTAssertEqual(project.name, "A")
        engine.redo()
        XCTAssertEqual(project.name, "B")
    }

    func testRenamingATaskOntoAnotherJoinsOrMovesIt() throws {
        engine.addEntry(text: "A: bug fix", start: start, end: start.addingTimeInterval(600), note: nil)
        engine.addEntry(text: "A: Bugfix", start: start.addingTimeInterval(600), end: start.addingTimeInterval(1200), note: nil)
        let typo = try XCTUnwrap(entries.first?.activity)
        engine.renameActivity(typo, to: "A: Bugfix")
        XCTAssertEqual(Set(entries.compactMap { $0.activity?.label }), ["A:Bugfix"])
        let bugfix = try XCTUnwrap(entries.first?.activity)
        engine.renameActivity(bugfix, to: "B: Bugfix")
        XCTAssertEqual(Set(entries.compactMap { $0.activity?.label }), ["B:Bugfix"])
    }

    func testSuggestionsFollowEdits() throws {
        XCTAssertTrue(engine.allSuggestions().isEmpty)
        engine.track("A: x")
        XCTAssertEqual(engine.allSuggestions().map(\.label), ["A:x"])
        XCTAssertNotNil(engine.projectColorHex(named: "a"))
        engine.renameProject(try XCTUnwrap(engine.currentActivity?.project), to: "Renamed")
        XCTAssertEqual(engine.allSuggestions().map(\.label), ["Renamed:x"])
        XCTAssertNil(engine.projectColorHex(named: "A"))
    }

    func testArchivedProjectsKeepTheirHistory() throws {
        engine.addEntry(text: "Old: x", start: start, end: start.addingTimeInterval(1800), note: nil)
        engine.setProjectArchived(try XCTUnwrap(entries.first?.activity?.project), true)
        XCTAssertEqual(engine.total(on: start), 1800)
        XCTAssertTrue(engine.allSuggestions().isEmpty, "archived projects leave the suggestions")
    }

    func testRoundingIsPerProjectPerDayAndNotStored() throws {
        settings.roundToMinutes = 5
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(7 * 60), note: nil)
        engine.addEntry(text: "A: y", start: start.addingTimeInterval(600), end: start.addingTimeInterval(18 * 60), note: nil)
        engine.addEntry(text: "A: z", start: start.addingTimeInterval(1200), end: start.addingTimeInterval(21 * 60), note: nil)
        engine.addEntry(text: "B: w", start: start.addingTimeInterval(1800), end: start.addingTimeInterval(31 * 60), note: nil)
        // A: 7 + 8 + 1 = 16 min → 15; B: 1 min → 5. Rounding each block would give 25.
        XCTAssertEqual(engine.total(on: start), 20 * 60)
        XCTAssertEqual(entries.first { $0.activity?.name == "x" }?.duration(), 7 * 60)
    }

    // MARK: Check-in schedule

    func testAskIsDueOneIntervalAfterTheLastCheckIn() {
        var asked = 0
        engine.onAskDue = { asked += 1 }
        advance(10)
        engine.track("A: x") // a check-in resets the schedule
        advance(19)
        engine.checkAsk(at: clock.now)
        XCTAssertEqual(asked, 0)
        advance(1)
        engine.checkAsk(at: clock.now)
        XCTAssertEqual(asked, 1)
        engine.checkAsk(at: clock.now)
        XCTAssertEqual(asked, 1, "does not ask twice in a row")
    }

    func testSwitchingAtACheckInSplitsTheTimeSinceTheLastOne() {
        engine.track("A: x")
        advance(20)
        engine.answerCheckIn("B: y")
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].end, start.addingTimeInterval(600))
        XCTAssertEqual(entries[1].start, start.addingTimeInterval(600))
        XCTAssertEqual(engine.currentActivity?.label, "B:y")
    }

    func testAnIgnoredCheckInCountsForTheNextSplit() {
        engine.track("A: x")
        advance(20)
        engine.markCheckedIn() // the reminder faded away
        advance(20)
        engine.answerCheckIn("B: y")
        XCTAssertEqual(entries[0].end, start.addingTimeInterval(30 * 60))
        XCTAssertEqual(entries[1].start, start.addingTimeInterval(30 * 60))
    }

    func testATypedTimeWinsOverTheSplit() {
        engine.track("A: x")
        advance(20)
        engine.answerCheckIn("B: y 2m ago")
        XCTAssertEqual(entries[1].start, clock.now.addingTimeInterval(-120))
    }

    func testSwitchingAtACheckInStartsNowWhenSplittingIsOff() {
        settings.splitsTimeAtCheckIn = false
        engine.track("A: x")
        advance(20)
        engine.answerCheckIn("B: y")
        XCTAssertEqual(entries[0].end, clock.now)
        XCTAssertEqual(entries[1].start, clock.now)
    }

    func testSplittingIsOnByDefault() {
        XCTAssertTrue(AppSettings(defaults: UserDefaults(suiteName: "timelet-tests-\(UUID().uuidString)")!).splitsTimeAtCheckIn)
    }

    func testNoAskOutsideWorkHoursOrWhileSnoozed() {
        var asked = 0
        engine.onAskDue = { asked += 1 }
        settings.workHoursOnly = true
        settings.workStartMinutes = 9 * 60
        settings.workEndMinutes = 9 * 60 + 30 // over at 9:30; it's 10:00
        advance(25)
        engine.tick()
        engine.checkAsk(at: clock.now)
        XCTAssertEqual(asked, 0)
        settings.workHoursOnly = false
        engine.snooze(for: 3600)
        advance(25)
        engine.tick()
        engine.checkAsk(at: clock.now)
        XCTAssertEqual(asked, 0)
    }

    func testDoneForTodayWaitsForTheNextWorkday() throws {
        settings.workHoursOnly = true
        settings.workDays = [2, 3, 4, 5, 6]
        engine.track("A: x")
        engine.doneForToday()
        let until = try XCTUnwrap(engine.snoozedUntil)
        let c = Calendar.current.dateComponents([.weekday, .hour], from: until)
        XCTAssertEqual(c.weekday, 5) // Thursday
        XCTAssertEqual(c.hour, 9)
        XCTAssertNil(engine.runningEntry)
    }

    // MARK: Away time

    func testIdleIsCarvedOutAndCanBeLogged() throws {
        var prompted: TimeInterval?
        engine.onAwayReturn = { prompted = $0 }
        engine.track("A: work")
        advance(30)
        idle = 12 * 60
        engine.checkIdle() // away since 12 minutes ago
        idle = 0
        engine.checkIdle() // back
        XCTAssertEqual(try XCTUnwrap(prompted), 12 * 60, accuracy: 1)
        XCTAssertEqual(entries[0].end, clock.now.addingTimeInterval(-12 * 60))
        XCTAssertNil(engine.runningEntry)

        engine.logAway(as: "Admin: Lunch", note: nil)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[1].activity?.label, "Admin:Lunch")
        XCTAssertEqual(engine.currentActivity?.label, "A:work", "resumes the previous task")
    }

    func testSleepCountsAsAway() {
        var prompted = false
        engine.onAwayReturn = { _ in prompted = true }
        engine.track("A: work")
        advance(20)
        engine.noteAway()
        advance(40)
        engine.noteBack()
        XCTAssertTrue(prompted)
        XCTAssertEqual(entries[0].end, start.addingTimeInterval(20 * 60))
    }

    func testLongAwayStopsInsteadOfPrompting() {
        var prompted = false
        engine.onAwayReturn = { _ in prompted = true }
        engine.track("A: work")
        advance(30)
        engine.noteAway()
        advance(5 * 60)
        engine.noteBack()
        XCTAssertFalse(prompted)
        XCTAssertNil(engine.pendingAway)
        XCTAssertNil(engine.runningEntry)
        XCTAssertEqual(engine.lastActivityLabel, "A:work")
    }

    func testDiscardingAwayTimeResumes() {
        engine.track("A: work")
        advance(30)
        engine.noteAway()
        advance(15)
        engine.noteBack()
        engine.finishAway(resume: true)
        XCTAssertEqual(engine.currentActivity?.label, "A:work")
        XCTAssertEqual(entries.count, 2)
    }

    // MARK: Launch recovery

    func testTaskLeftRunningWhenTheAppQuitEndsAtTheLastHeartbeat() {
        engine.track("A: work")
        advance(45)
        engine.writeHeartbeat()
        let quitAt = clock.now
        advance(60) // app closed for an hour

        let relaunched = makeEngine()
        XCTAssertNil(relaunched.runningEntry)
        XCTAssertEqual(entries[0].end, quitAt)
        XCTAssertEqual(relaunched.pendingAway?.duration, 3600)
        XCTAssertEqual(relaunched.lastActivityLabel, "A:work")
    }

    func testRecentHeartbeatKeepsTheTaskRunning() {
        engine.track("A: work")
        advance(10)
        engine.writeHeartbeat()
        advance(1)
        let relaunched = makeEngine()
        XCTAssertEqual(relaunched.currentActivity?.label, "A:work")
    }

    // MARK: Suggestions

    func testSuggestionsRankRecentAndMatching() {
        engine.addEntry(text: "Timelet: Design", start: start.addingTimeInterval(-7200), end: start.addingTimeInterval(-3600), note: nil)
        engine.addEntry(text: "Client-X: Auth", start: start.addingTimeInterval(-3600), end: start, note: nil)
        XCTAssertEqual(engine.suggestions(matching: "", limit: 5).first?.label, "Client-X:Auth")
        XCTAssertEqual(engine.suggestions(matching: "des", limit: 5).first?.label, "Timelet:Design")
    }

    func testDeletingAProjectForgetsItsTask() throws {
        engine.track("A: x")
        let project = try XCTUnwrap(engine.currentActivity?.project)
        engine.deleteProject(project)
        XCTAssertNil(engine.runningEntry)
        XCTAssertNil(engine.lastActivityLabel)
        XCTAssertTrue(entries.isEmpty)
    }

    func testDaySummaryGaps() {
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(3600), note: nil)
        engine.addEntry(text: "A: y", start: start.addingTimeInterval(5400), end: start.addingTimeInterval(7200), note: nil)
        let summary = DaySummary.build(entries: entries, day: start, now: start.addingTimeInterval(9000), step: 0)
        let gaps = summary.gaps(from: start.addingTimeInterval(-1800), to: start.addingTimeInterval(9000))
        XCTAssertEqual(gaps.map(\.duration), [1800, 1800, 1800])
        XCTAssertEqual(summary.totalTracked, 5400)
    }

    func testUntrackedRunsFromWorkStartToNowAndFlagsSlips() {
        settings.workStartMinutes = 9 * 60
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(3600), note: nil)          // 10–11
        engine.addEntry(text: "A: y", start: start.addingTimeInterval(3600), end: start.addingTimeInterval(3720), note: nil) // 2 min slip
        let now = start.addingTimeInterval(3 * 3600) // 13:00
        let summary = DaySummary.build(entries: entries, day: start, now: now, step: 0)
        let gaps = summary.untracked(day: start, now: now, workStartMinutes: settings.workStartMinutes)
        XCTAssertEqual(gaps, [DateInterval(start: start.addingTimeInterval(-3600), end: start),
                              DateInterval(start: start.addingTimeInterval(3720), end: now)])
        XCTAssertEqual(summary.shortBlocks.map(\.name), ["y"])
    }

    func testTimesheetRowsAddUp() {
        settings.roundToMinutes = 15
        engine.addEntry(text: "A: x", start: start, end: start.addingTimeInterval(50 * 60), note: nil)
        engine.addEntry(text: "B: y", start: start.addingTimeInterval(86_400), end: start.addingTimeInterval(86_400 + 20 * 60), note: nil)
        let model = WeekModel.build(entries: entries, weekDate: start, now: start, step: settings.roundingStep)
        let lines = model.timesheetText.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0].count, 9)
        XCTAssertEqual(lines[1].first, "A")
        XCTAssertEqual(lines[1].last, "0:45")
        XCTAssertEqual(lines[2].last, "0:15")
        XCTAssertEqual(lines[3].last, "1:00")
    }

    func testAFocusKeepsCheckInsQuiet() {
        engine.track("A: x")
        XCTAssertTrue(engine.canAsk)
        engine.quietForFocus = true
        XCTAssertFalse(engine.canAsk)
        var asked = 0
        engine.onAskDue = { asked += 1 }
        advance(25)
        engine.checkAsk(at: clock.now)
        XCTAssertEqual(asked, 0)
        engine.quietForFocus = false
        advance(1)
        engine.checkAsk(at: clock.now)
        XCTAssertEqual(asked, 1)
    }

    // MARK: Gaps

    func testExtendStretchesTheBlockBeforeAndAfterAGap() {
        let morning = start
        engine.addEntry(text: "A: One", start: morning, end: morning.addingTimeInterval(3600), note: nil)
        engine.addEntry(text: "B: Two", start: morning.addingTimeInterval(7200), end: morning.addingTimeInterval(9000), note: nil)
        let halfway = morning.addingTimeInterval(5400)

        engine.extend(entries[0], over: DateInterval(start: morning.addingTimeInterval(3600), end: halfway))
        XCTAssertEqual(entries[0].end, halfway)

        engine.extend(entries[1], over: DateInterval(start: halfway, end: morning.addingTimeInterval(7200)))
        XCTAssertEqual(entries[1].start, halfway)
    }

    func testExtendIgnoresABlockThatDoesNotTouchTheGap() {
        engine.addEntry(text: "A: One", start: start, end: start.addingTimeInterval(600), note: nil)
        engine.extend(entries[0], over: DateInterval(start: start.addingTimeInterval(1200), duration: 600))
        XCTAssertEqual(entries[0].end, start.addingTimeInterval(600))
        XCTAssertEqual(entries[0].start, start)
    }

    // MARK: Search

    func testSearchMatchesTaskProjectAndNoteOnce() {
        engine.addEntry(text: "Client-X: Auth bugfix", start: start, end: start.addingTimeInterval(600), note: "token refresh")
        engine.addEntry(text: "Timelet: Design", start: start.addingTimeInterval(600), end: start.addingTimeInterval(1200), note: "auth screen")
        engine.addEntry(text: "Admin: Standup", start: start.addingTimeInterval(1200), end: start.addingTimeInterval(1800), note: nil)

        XCTAssertEqual(engine.search("auth").map { $0.activity?.name }, ["Design", "Auth bugfix"])
        XCTAssertEqual(engine.search("client-x: auth").count, 1)
        XCTAssertEqual(engine.search("REFRESH").count, 1)
        XCTAssertEqual(engine.search("  ").count, 0)
    }
}
