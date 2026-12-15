import Foundation
import SwiftData

// The local data model. Persistence is SwiftData in v1; the app talks to it only
// through `TrackingStore`, so a networked backend could replace the storage later
// without touching the UI.

@Model
final class Project {
    var name: String = ""
    var colorHex: String = ""
    var isArchived: Bool = false
    var createdAt: Date = Date.now
    /// Palette assignment order — also used as a stable sort key.
    var order: Int = 0

    @Relationship(deleteRule: .cascade, inverse: \Activity.project)
    var activities: [Activity] = []

    init(name: String, colorHex: String, order: Int = 0, createdAt: Date = .now) {
        self.name = name
        self.colorHex = colorHex
        self.order = order
        self.createdAt = createdAt
    }
}

@Model
final class Activity {
    var name: String = ""
    var project: Project?

    @Relationship(deleteRule: .cascade, inverse: \Entry.activity)
    var entries: [Entry] = []

    init(name: String, project: Project? = nil) {
        self.name = name
        self.project = project
    }

    /// `Group:Activity` — the canonical entry-text form.
    var label: String { "\(project?.name ?? "General"):\(name)" }
}

@Model
final class Entry {
    var start: Date = Date.now
    /// `nil` while the entry is still running.
    var end: Date?
    var activity: Activity?
    var note: String?

    init(start: Date = .now, end: Date? = nil, activity: Activity? = nil, note: String? = nil) {
        self.start = start
        self.end = end
        self.activity = activity
        self.note = note
    }

    var isRunning: Bool { end == nil }

    /// Exact elapsed time; for a running entry this grows relative to `now`. Rounded totals
    /// come from `Totals`.
    func duration(asOf now: Date = .now) -> TimeInterval {
        max(0, (end ?? now).timeIntervalSince(start))
    }

    /// The note if it has non-whitespace content, else `nil`.
    var trimmedNote: String? {
        guard let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else { return nil }
        return note
    }
}

extension Entry {
    /// Entries that start inside `interval`: the scope of every per-day and per-period view.
    static func starting(in interval: DateInterval) -> Predicate<Entry> {
        let s = interval.start, e = interval.end
        return #Predicate { $0.start >= s && $0.start < e }
    }
}

// MARK: - Schema versions

/// The store's schema history. A change to the models adds a version here (with frozen copies of
/// the old models) and a migration stage, so an existing store is upgraded rather than refused.
enum TimeletSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Project.self, Activity.self, Entry.self] }
}

enum TimeletMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [TimeletSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
