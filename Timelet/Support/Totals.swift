import Foundation
import SwiftData

/// Reported totals. With rounding on (Settings › Round durations), each project's time on each
/// day is rounded once, so many short blocks are not each inflated to a whole step. Blocks
/// themselves always show their exact length, and the running block is never rounded.
enum Totals {
    struct Key: Hashable {
        let project: PersistentIdentifier?
        let day: Date
    }

    /// Exact seconds rounded to the nearest `step` (at least one step); `step` 0 keeps them exact.
    static func round(_ seconds: TimeInterval, step: TimeInterval) -> TimeInterval {
        guard step > 0, seconds > 0 else { return seconds }
        return max(step, (seconds / step).rounded() * step)
    }

    /// Reported seconds per project per day.
    static func byProjectDay(_ entries: [Entry], now: Date, step: TimeInterval,
                             calendar: Calendar = .current) -> [Key: TimeInterval] {
        var completed: [Key: TimeInterval] = [:]
        var running: [Key: TimeInterval] = [:]
        for entry in entries {
            let key = Key(project: entry.activity?.project?.persistentModelID, day: calendar.startOfDay(for: entry.start))
            if entry.isRunning {
                running[key, default: 0] += entry.duration(asOf: now)
            } else {
                completed[key, default: 0] += entry.duration(asOf: now)
            }
        }
        var out = completed.mapValues { round($0, step: step) }
        for (key, seconds) in running { out[key, default: 0] += seconds }
        return out
    }

    /// Reported seconds per project.
    static func byProject(_ entries: [Entry], now: Date, step: TimeInterval) -> [PersistentIdentifier: TimeInterval] {
        var out: [PersistentIdentifier: TimeInterval] = [:]
        for (key, seconds) in byProjectDay(entries, now: now, step: step) {
            guard let project = key.project else { continue }
            out[project, default: 0] += seconds
        }
        return out
    }

    /// Reported seconds for all of `entries`.
    static func sum(_ entries: [Entry], now: Date, step: TimeInterval) -> TimeInterval {
        byProjectDay(entries, now: now, step: step).values.reduce(0, +)
    }
}
