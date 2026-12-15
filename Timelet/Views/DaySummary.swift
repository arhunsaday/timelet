import Foundation
import SwiftData

/// One time block (a single `Entry`) for display + editing.
struct EntryRow: Identifiable {
    let id: PersistentIdentifier
    let entry: Entry
    let name: String
    let colorHex: String
    let start: Date
    let end: Date
    let total: TimeInterval
    let isRunning: Bool
}

/// A project's blocks for a given day.
struct ProjectGroup: Identifiable {
    let id: PersistentIdentifier
    let name: String
    let colorHex: String
    let total: TimeInterval
    let rows: [EntryRow]

    /// Minor projects render as compact 2-up cards (name + duration only), matching the mock.
    var isCompact: Bool { total < 3600 && rows.count <= 1 && !(rows.first?.isRunning ?? false) }
}

/// Groups a day's entries (one row per block, the running one included) by project.
struct DaySummary {
    let projects: [ProjectGroup]
    /// Every block of the day in time order, for the timeline.
    let blocks: [EntryRow]
    let totalTracked: TimeInterval
    var isEmpty: Bool { projects.isEmpty }

    /// Project totals are rounded per Settings (`step`); rows keep exact durations.
    static func build(entries: [Entry], day: Date, now: Date, step: TimeInterval) -> DaySummary {
        let cal = Calendar.current
        var buckets: [PersistentIdentifier: (project: Project, rows: [EntryRow])] = [:]
        var blocks: [EntryRow] = []
        let dayEntries = entries.filter { cal.isDate($0.start, inSameDayAs: day) }
        let totals = Totals.byProject(dayEntries, now: now, step: step)
        for entry in dayEntries {
            guard let activity = entry.activity, let project = activity.project else { continue }
            let row = EntryRow(
                id: entry.persistentModelID, entry: entry, name: activity.name, colorHex: project.colorHex,
                start: entry.start, end: entry.end ?? now, total: entry.duration(asOf: now), isRunning: entry.end == nil
            )
            buckets[project.persistentModelID, default: (project, [])].rows.append(row)
            blocks.append(row)
        }

        let projects = buckets.values.map { bucket -> ProjectGroup in
            let rows = bucket.rows.sorted { $0.start > $1.start }
            return ProjectGroup(
                id: bucket.project.persistentModelID,
                name: bucket.project.name,
                colorHex: bucket.project.colorHex,
                total: totals[bucket.project.persistentModelID] ?? 0,
                rows: rows
            )
        }
        .sorted { ($0.total, $1.name) > ($1.total, $0.name) }

        return DaySummary(projects: projects, blocks: blocks.sorted { $0.start < $1.start },
                          totalTracked: projects.reduce(0) { $0 + $1.total })
    }

    /// Untracked stretches between `from` and `to` (at least `minimum` long), for the timeline.
    func gaps(from: Date, to: Date, minimum: TimeInterval = 10 * 60) -> [DateInterval] {
        var out: [DateInterval] = []
        var cursor = from
        for b in blocks {
            if b.start.timeIntervalSince(cursor) >= minimum { out.append(DateInterval(start: cursor, end: b.start)) }
            cursor = max(cursor, b.end)
        }
        if to.timeIntervalSince(cursor) >= minimum { out.append(DateInterval(start: cursor, end: to)) }
        return out
    }

    /// The day's untracked stretches: from the start of work (or the first block, if earlier) to
    /// now for today, or to the last block for another day.
    func untracked(day: Date, now: Date, workStartMinutes: Int) -> [DateInterval] {
        let workStart = Calendar.current.startOfDay(for: day).addingTimeInterval(TimeInterval(workStartMinutes * 60))
        let from = min(blocks.first?.start ?? workStart, workStart)
        let to = Calendar.current.isDate(day, inSameDayAs: now) ? now : (blocks.map(\.end).max() ?? from)
        return gaps(from: from, to: to)
    }

    /// Finished blocks under five minutes: usually a slip worth merging or deleting.
    var shortBlocks: [EntryRow] { blocks.filter { !$0.isRunning && $0.total < 5 * 60 } }

    /// Per-project totals for a given day (sidebar), keyed by project id.
    static func projectTotals(entries: [Entry], day: Date, now: Date, step: TimeInterval) -> [PersistentIdentifier: TimeInterval] {
        Totals.byProject(entries.filter { Calendar.current.isDate($0.start, inSameDayAs: day) }, now: now, step: step)
    }
}
