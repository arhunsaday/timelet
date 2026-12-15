import SwiftUI

/// The end-of-day review, shown on top of the day after Done for Today (or Tracking › Review
/// Day): what is still untracked and which blocks look like slips, each fixable in one click.
struct DayReviewCard: View {
    let summary: DaySummary
    let date: Date
    @Environment(TrackingEngine.self) private var engine
    @Environment(AppSettings.self) private var settings
    @Environment(UICoordinator.self) private var ui
    @Environment(ContextSuggester.self) private var suggester

    var body: some View {
        let gaps = summary.untracked(day: date, now: engine.now, workStartMinutes: settings.workStartMinutes)
        let short = summary.shortBlocks
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "checklist").foregroundStyle(Theme.accent)
                Text("Review the day")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Done") { withAnimation { ui.reviewDate = nil } }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.cardHeaderBackground)
            Hairline(color: Theme.stroke)

            if gaps.isEmpty && short.isEmpty {
                Label("Every stretch is tracked", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(14)
            }
            ForEach(Array(gaps.enumerated()), id: \.element.start) { index, gap in
                if index > 0 { Hairline() }
                gapRow(gap)
            }
            if !gaps.isEmpty && !short.isEmpty { Hairline() }
            ForEach(Array(short.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Hairline() }
                shortRow(row)
            }
        }
        .groupedCard()
    }

    private func gapRow(_ gap: DateInterval) -> some View {
        let before = summary.blocks.last { $0.end == gap.start && !$0.isRunning }
        let meeting = suggester.events(on: date, now: engine.now)
            .compactMap { e in e.interval.intersection(with: gap).map { (e, $0) } }
            .filter { $0.1.duration >= 5 * 60 }
            .max { $0.1.duration < $1.1.duration }
        return HStack(spacing: 10) {
            Image(systemName: "questionmark.circle").foregroundStyle(Theme.textQuaternary)
            Text(Format.timeRange(gap.start, gap.end)).monospacedDigit().foregroundStyle(Theme.textTertiary)
            Text("\(Format.duration(gap.duration)) untracked").foregroundStyle(Theme.textPrimary)
            Spacer()
            if let (event, overlap) = meeting {
                Button("Log “\(event.title)”") {
                    engine.addEntry(text: suggester.label(for: event), start: overlap.start, end: overlap.end, note: nil)
                    suggester.learn(WorkContext(eventTitle: event.title), label: suggester.label(for: event))
                }
                .lineLimit(1)
                .help("\(suggester.label(for: event).asDisplayLabel) · \(Format.timeRange(overlap.start, overlap.end))")
            } else if let before, let label = before.entry.activity?.label {
                Button("Extend \(label.asDisplayLabel)") { engine.extend(before.entry, over: gap) }
                    .lineLimit(1)
            }
            Button("Fill…") {
                let neighbours = [before, summary.blocks.first { $0.start == gap.end }].compactMap { $0?.entry.activity?.label }
                ui.requestAddEntry(start: gap.start, end: gap.end, suggested: (meeting.map { [suggester.label(for: $0.0)] } ?? []) + neighbours)
            }
        }
        .font(.system(size: 12.5))
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func shortRow(_ row: EntryRow) -> some View {
        HStack(spacing: 10) {
            ColorSwatch(hex: row.colorHex, size: 9)
            Text(Format.timeRange(row.start, row.end)).monospacedDigit().foregroundStyle(Theme.textTertiary)
            Text(row.entry.activity?.label.asDisplayLabel ?? row.name).lineLimit(1)
            Text(Format.duration(row.total)).foregroundStyle(Theme.textTertiary).monospacedDigit()
            Spacer()
            if let previous = engine.mergeCandidate(before: row.entry) {
                Button("Merge with Previous") { engine.merge(previous, row.entry) }
            }
            Button("Delete", role: .destructive) { engine.deleteEntry(row.entry) }
        }
        .font(.system(size: 12.5))
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
