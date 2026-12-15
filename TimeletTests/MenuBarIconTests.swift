import XCTest
@testable import Timelet

final class MenuBarIconTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func state(running: Bool = true, paused: Bool = false, focusing: Bool = false, onBreak: Bool = false,
                       nextAskIn: TimeInterval? = 600, focusRemaining: TimeInterval = 0) -> MenuBarIcon.State {
        MenuBarIcon.state(running: running, paused: paused, focusing: focusing, onBreak: onBreak,
                          nextAsk: nextAskIn.map { now.addingTimeInterval($0) }, askInterval: 1200,
                          focusRemaining: focusRemaining, focusLength: 1500, now: now)
    }

    func testWedgeFillsTowardsTheNextCheckIn() {
        XCTAssertEqual(state(nextAskIn: 1200), .tracking(progress: 0))
        XCTAssertEqual(state(nextAskIn: 600), .tracking(progress: 0.5))
        XCTAssertEqual(state(nextAskIn: 588), .tracking(progress: 0.5), "snaps to 2.5% steps")
        XCTAssertEqual(state(nextAskIn: -30), .tracking(progress: 1), "an overdue check-in stays full")
        XCTAssertEqual(state(nextAskIn: nil), .tracking(progress: 1), "no check-in coming")
    }

    func testFocusShowsWhatIsLeft() {
        XCTAssertEqual(state(focusing: true, focusRemaining: 375), .focusing(remaining: 0.25))
    }

    func testStatesTakePrecedence() {
        XCTAssertEqual(state(running: false), .idle)
        XCTAssertEqual(state(running: false, paused: true), .paused)
        XCTAssertEqual(state(running: false, paused: true, onBreak: true), .onBreak, "a break pauses tracking")
    }
}
