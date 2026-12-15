import SwiftUI

/// Renames a task, moves it to another project (`Project: task`), or joins it with an existing
/// task, e.g. to fix a typo that split one task in two.
struct TaskRenameView: View {
    let activity: Activity
    @Environment(TrackingEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(activity: Activity) {
        self.activity = activity
        _text = State(initialValue: activity.label.asDisplayLabel)
    }

    private var target: (project: String, activity: String) { EntryParser.splitLabel(text) }

    /// Another task already has this label: saving joins the two.
    private var joins: Bool {
        engine.allSuggestions().contains {
            $0.label.caseInsensitiveCompare("\(target.project):\(target.activity)") == .orderedSame
                && $0.label != activity.label
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename task").font(.system(size: 15, weight: .semibold))
            TaskField(text: $text, autofocus: true)
            Text(joins
                 ? "Joins “\(target.project): \(target.activity)”. Its \(activity.entries.count) blocks move there."
                 : "\(activity.entries.count) blocks are updated. This can't be undone.")
                .font(.system(size: 11.5))
                .foregroundStyle(joins ? Theme.accent : Theme.textTertiary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(joins ? "Join" : "Rename") {
                    engine.renameActivity(activity, to: text)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
