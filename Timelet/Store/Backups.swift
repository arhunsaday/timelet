import AppKit
import Foundation
import OSLog
import SQLite3

/// Daily copies of the store in `<data directory>/Backups`, the last 30 kept. Copies are made
/// with SQLite's `VACUUM INTO`, which reads a consistent snapshot even while Timelet is writing.
enum Backups {
    static let keep = 30
    private static let pendingRestoreKey = "pendingRestore"
    private static let log = Logger(subsystem: "com.timelet.app", category: "backups")

    static func directory(for store: URL) -> URL {
        store.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
    }

    /// Daily backups, newest first.
    static func list(for store: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory(for: store), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("Timelet-") && $0.pathExtension == "store" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// The day a backup was made, from its name.
    static func date(of backup: URL) -> Date? {
        let name = backup.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "Timelet-", with: "")
        return dayFormatter.date(from: name)
    }

    /// Makes today's backup unless it exists, then drops all but the newest `keep`.
    @discardableResult
    static func backUpIfNeeded(store: URL, now: Date = .now) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: store.path) else { return nil }
        let dir = directory(for: store)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("Timelet-\(dayFormatter.string(from: now)).store")
        guard !fm.fileExists(atPath: target.path) else { return nil }
        try copy(store, to: target)
        for old in list(for: store).dropFirst(keep) { try? fm.removeItem(at: old) }
        log.info("Backed up to \(target.lastPathComponent, privacy: .public)")
        return target
    }

    /// A consistent single-file copy of the SQLite database at `source`.
    static func copy(_ source: URL, to target: URL) throws {
        let fm = FileManager.default
        let partial = target.appendingPathExtension("partial")
        try? fm.removeItem(at: partial)
        var db: OpaquePointer?
        guard sqlite3_open_v2(source.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            defer { sqlite3_close(db) }
            throw BackupError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_close(db) }
        let sql = "VACUUM INTO '\(partial.path.replacingOccurrences(of: "'", with: "''"))'"
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw BackupError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        try fm.moveItem(at: partial, to: target)
    }

    /// Restoring needs the store closed: it is done at the next launch.
    static func scheduleRestore(_ backup: URL, defaults: UserDefaults = .standard) {
        defaults.set(backup.path, forKey: pendingRestoreKey)
    }

    /// Call before opening the store.
    static func performPendingRestore(store: URL, defaults: UserDefaults = .standard) {
        guard let path = defaults.string(forKey: pendingRestoreKey) else { return }
        defaults.removeObject(forKey: pendingRestoreKey)
        do {
            try restore(URL(fileURLWithPath: path), over: store)
        } catch {
            log.error("Restore failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Replaces the (closed) store with `backup`. The current store is kept in the backups
    /// folder as `before-restore-…`, so a restore can itself be undone.
    static func restore(_ backup: URL, over store: URL, now: Date = .now) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: backup.path) else { throw BackupError.missing(backup.lastPathComponent) }
        let dir = directory(for: store)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = stampFormatter.string(from: now)
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: store.path + suffix) {
            try fm.moveItem(atPath: store.path + suffix, toPath: dir.appendingPathComponent("before-restore-\(stamp).store").path + suffix)
        }
        try fm.copyItem(at: backup, to: store)
        log.info("Restored \(backup.lastPathComponent, privacy: .public)")
    }

    /// Quits and opens Timelet again, e.g. after scheduling a restore.
    @MainActor
    static func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    enum BackupError: LocalizedError {
        case sqlite(String)
        case missing(String)
        var errorDescription: String? {
            switch self {
            case .sqlite(let message): message
            case .missing(let name): String(localized: "\(name) no longer exists.")
            }
        }
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f
    }()
}
