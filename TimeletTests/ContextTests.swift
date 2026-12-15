import XCTest
@testable import Timelet

@MainActor
final class ContextTests: XCTestCase {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func suggestion(_ label: String, minutesAgo: Double) -> TaskSuggestion {
        let (p, a) = EntryParser.splitLabel(label)
        return TaskSuggestion(project: p, activity: a, colorHex: "000000", lastUsed: now.addingTimeInterval(-minutesAgo * 60), uses: 1)
    }

    func testWindowWordsKeepTicketsAndDropNoise() {
        XCTAssertEqual(WorkContext.words("PROJ-123 fix login — timelet — Visual Studio Code"),
                       ["proj-123", "fix", "login", "timelet"])
        let context = WorkContext(appName: "Code", bundleID: "com.microsoft.VSCode", windowTitle: "main.swift — timelet", eventTitle: "Standup")
        XCTAssertEqual(context.keys, ["app:com.microsoft.VSCode", "word:main", "word:swift", "word:timelet", "event:standup"])
    }

    func testMemoryPrefersWhatWasAnsweredInThatContext() {
        let memory = ContextMemory(url: nil)
        let code = WorkContext(bundleID: "code", windowTitle: "auth.swift — client-x")
        let mail = WorkContext(bundleID: "mail")
        memory.learn(code, label: "Client-X:Auth")
        memory.learn(mail, label: "Admin:Email")
        let scores = memory.scores(for: WorkContext(bundleID: "code", windowTitle: "session.swift — client-x"))
        XCTAssertGreaterThan(scores["Client-X:Auth"] ?? 0, 2)
        XCTAssertNil(scores["Admin:Email"])
    }

    func testRecentHabitsWin() {
        let memory = ContextMemory(url: nil)
        let slack = WorkContext(bundleID: "slack")
        for _ in 0..<3 { memory.learn(slack, label: "Admin:Chat") }
        for _ in 0..<6 { memory.learn(slack, label: "Client-X:Support") }
        let scores = memory.scores(for: slack)
        XCTAssertGreaterThan(scores["Client-X:Support"] ?? 0, scores["Admin:Chat"] ?? 0)
    }

    func testMemoryPersists() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("context-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        ContextMemory(url: url).learn(WorkContext(eventTitle: "Sprint review"), label: "Client-X:Ceremonies")
        XCTAssertEqual(ContextMemory(url: url).label(forEvent: "SPRINT REVIEW"), "Client-X:Ceremonies")
    }

    func testFittingTasksComeFirstThenRecency() {
        let defaults = UserDefaults(suiteName: "timelet-context-\(UUID().uuidString)")!
        let suggester = ContextSuggester(memory: ContextMemory(url: nil), settings: AppSettings(defaults: defaults))
        let all = [suggestion("Admin:Email", minutesAgo: 5), suggestion("Timelet:Refactor", minutesAgo: 60),
                   suggestion("Client-X:Auth", minutesAgo: 30)]
        let xcode = WorkContext(appName: "Xcode", bundleID: "xcode", windowTitle: "Engine.swift — Timelet")
        let ordered = suggester.order(all, for: xcode)
        XCTAssertEqual(ordered.map(\.label), ["Timelet:Refactor", "Admin:Email", "Client-X:Auth"],
                       "a project named in the window title fits even before anything is learned")
        XCTAssertEqual(ordered.first?.hint, .context("Xcode"))
        XCTAssertNil(ordered.last?.hint)

        suggester.learn(WorkContext(appName: "Xcode", bundleID: "xcode"), label: "Client-X:Auth")
        suggester.learn(WorkContext(appName: "Xcode", bundleID: "xcode"), label: "Client-X:Auth")
        XCTAssertEqual(suggester.order(all, for: WorkContext(appName: "Xcode", bundleID: "xcode")).first?.label, "Client-X:Auth")
    }

    func testNoContextKeepsRecency() {
        let defaults = UserDefaults(suiteName: "timelet-context-\(UUID().uuidString)")!
        let suggester = ContextSuggester(memory: ContextMemory(url: nil), settings: AppSettings(defaults: defaults))
        let all = [suggestion("A:old", minutesAgo: 60), suggestion("B:new", minutesAgo: 1)]
        XCTAssertEqual(suggester.order(all, for: WorkContext()).map(\.label), ["B:new", "A:old"])
    }
}
