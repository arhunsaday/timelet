import SQLite3
import XCTest
@testable import Timelet

final class BackupsTests: XCTestCase {
    var dir: URL!
    var store: URL { dir.appendingPathComponent("Timelet.store") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("timelet-backups-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try exec(store, "PRAGMA journal_mode=WAL; CREATE TABLE ZENTRY (Z_PK INTEGER PRIMARY KEY, ZNOTE TEXT); INSERT INTO ZENTRY (ZNOTE) VALUES ('a'), ('b');")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func day(_ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 12))!
    }

    private func exec(_ url: URL, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    private func count(_ url: URL) -> Int {
        var db: OpaquePointer?
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "SELECT count(*) FROM ZENTRY", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return -1 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    func testOneBackupPerDayWithTheDataSoFar() throws {
        let first = try XCTUnwrap(try Backups.backUpIfNeeded(store: store, now: day(1)))
        XCTAssertEqual(count(first), 2)
        try exec(store, "INSERT INTO ZENTRY (ZNOTE) VALUES ('c');")
        XCTAssertNil(try Backups.backUpIfNeeded(store: store, now: day(1)), "already backed up today")
        let second = try XCTUnwrap(try Backups.backUpIfNeeded(store: store, now: day(2)))
        XCTAssertEqual(count(second), 3)
        XCTAssertEqual(Backups.list(for: store).map(\.lastPathComponent), [second, first].map(\.lastPathComponent))
        XCTAssertEqual(Backups.date(of: first).map { Calendar.current.isDate($0, inSameDayAs: day(1)) }, true)
    }

    func testOnlyTheNewestAreKept() throws {
        for d in 1...(Backups.keep + 2) {
            try Backups.backUpIfNeeded(store: store, now: day(1).addingTimeInterval(TimeInterval(d) * 86_400))
        }
        let list = Backups.list(for: store)
        XCTAssertEqual(list.count, Backups.keep)
        XCTAssertEqual(list.last.flatMap(Backups.date(of:)).map { Calendar.current.isDate($0, inSameDayAs: day(4)) }, true)
    }

    func testRestoreKeepsTheReplacedStore() throws {
        let backup = try XCTUnwrap(try Backups.backUpIfNeeded(store: store, now: day(1)))
        try exec(store, "INSERT INTO ZENTRY (ZNOTE) VALUES ('c');")
        try Backups.restore(backup, over: store, now: day(2))
        XCTAssertEqual(count(store), 2)
        let aside = try FileManager.default.contentsOfDirectory(atPath: Backups.directory(for: store).path)
            .filter { $0.hasPrefix("before-restore-") && $0.hasSuffix(".store") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(count(Backups.directory(for: store).appendingPathComponent(aside[0])), 3)
        XCTAssertEqual(Backups.list(for: store).map(\.lastPathComponent), [backup.lastPathComponent], "the set-aside store is not a daily backup")
    }

    func testPendingRestoreRunsOnce() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "timelet-backups-\(UUID().uuidString)"))
        let backup = try XCTUnwrap(try Backups.backUpIfNeeded(store: store, now: day(1)))
        try exec(store, "DELETE FROM ZENTRY;")
        Backups.scheduleRestore(backup, defaults: defaults)
        Backups.performPendingRestore(store: store, defaults: defaults)
        XCTAssertEqual(count(store), 2)
        try exec(store, "DELETE FROM ZENTRY;")
        Backups.performPendingRestore(store: store, defaults: defaults)
        XCTAssertEqual(count(store), 0)
    }
}
