import Foundation
import OSLog

/// Learns which task goes with which context (app, window words, meeting) from the person's own
/// check-in answers, and scores tasks for a new context. Recent habits weigh more: every answer
/// fades what each context remembered before. Stored as JSON next to the store.
@MainActor
final class ContextMemory {
    /// Context key → task label → weight.
    private(set) var weights: [String: [String: Double]]
    private let url: URL?
    private static let fade = 0.9
    private static let perKey = 8
    private static let log = Logger(subsystem: "com.timelet.app", category: "context")

    /// `url` nil keeps the memory in memory only (tests, demo data).
    init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let stored = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            weights = stored
        } else {
            weights = [:]
        }
    }

    func learn(_ context: WorkContext, label: String) {
        for key in context.keys {
            var labels = (weights[key] ?? [:]).mapValues { $0 * Self.fade }
            labels[label, default: 0] += 1
            let kept = labels.filter { $0.value >= 0.05 }.sorted { $0.value > $1.value }.prefix(Self.perKey)
            weights[key] = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        save()
    }

    /// How well each known task fits `context`, from 0 to about 3: the app counts up to 1, the
    /// window words together up to 2 (more specific), a meeting up to 2.
    func scores(for context: WorkContext) -> [String: Double] {
        var out: [String: Double] = [:]
        let known = context.keys.filter { weights[$0] != nil }
        let wordKeys = known.filter { $0.hasPrefix("word:") }.count
        for key in known {
            guard let labels = weights[key] else { continue }
            let total = labels.values.reduce(0, +)
            guard total > 0 else { continue }
            let factor = key.hasPrefix("word:") ? 2 / Double(wordKeys) : (key.hasPrefix("event:") ? 2 : 1)
            for (label, weight) in labels { out[label, default: 0] += factor * weight / total }
        }
        return out
    }

    /// The task most often given for a meeting with this title.
    func label(forEvent title: String) -> String? {
        weights["event:\(title.lowercased())"]?.max { $0.value < $1.value }?.key
    }

    private func save() {
        guard let url else { return }
        do {
            try JSONEncoder().encode(weights).write(to: url, options: .atomic)
        } catch {
            Self.log.error("Saving context memory failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
