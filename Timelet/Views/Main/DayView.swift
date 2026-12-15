import SwiftUI
import SwiftData

/// Day screen (2a detail): headline total, a timeline of the day with clickable gaps, and
/// project cards. Clicking a block opens the editor.
struct DayView: View {
    let date: Date
    @Environment(TrackingEngine.self) private var engine
    @Environment(AppSettings.self) private var settings
    @Environment(UICoordinator.self) private var ui
    @Query private var entries: [Entry]
    @State private var editing: Entry?

    init(date: Date) {
        self.date = date
        _entries = Query(filter: Entry.starting(in: Format.dayInterval(date)), sort: \Entry.start)
    }

    var body: some View {
        let summary = DaySummary.build(entries: entries, day: date, now: engine.now, step: settings.roundingStep)

        Group {
            if summary.isEmpty {
                if isToday { EmptyStateView() } else { emptyDay }
            } else {
                ScrollView {
                    DayContent(summary: summary, date: date, onSelect: { editing = $0 })
                        .padding(.horizontal, 20)
                        .padding(.vertical, 18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.contentBackground)
        .overlay(alignment: .bottom) { UndoBanner() }
        .sheet(item: $editing) { EntryEditorView(entry: $0) }
    }

    private var isToday: Bool { Calendar.current.isDate(date, inSameDayAs: engine.now) }

    private var emptyDay: some View {
        VStack(spacing: 12) {
            Image(systemName: "moon.zzz")
                .font(.system(size: 34))
                .foregroundStyle(Theme.textQuaternary)
            Text("No time tracked")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(Format.longDate(date))
                .font(.system(size: 13))
                .foregroundStyle(Theme.textTertiary)
            Button("Add time for this day…") { ui.requestAddEntry() }
                .buttonStyle(.link)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The scrollable body of a day: headline, timeline, cards. Pure (takes a prebuilt summary)
/// so it can be rendered outside a ScrollView.
struct DayContent: View {
    let summary: DaySummary
    let date: Date
    var onSelect: (Entry) -> Void = { _ in }
    @Environment(TrackingEngine.self) private var engine
    @Environment(AppSettings.self) private var settings
    @Environment(UICoordinator.self) private var ui

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let review = ui.reviewDate, Calendar.current.isDate(review, inSameDayAs: date) {
                DayReviewCard(summary: summary, date: date)
            }
            DayTimeline(summary: summary, date: date, onSelect: onSelect)
            ForEach(fullCards) { ProjectCard(project: $0, onSelect: onSelect) }
            ForEach(Array(compactRows.enumerated()), id: \.offset) { _, pair in
                HStack(alignment: .top, spacing: 14) {
                    ForEach(pair) { CompactProjectCard(project: $0, onSelect: onSelect) }
                    if pair.count == 1 { Color.clear.frame(maxWidth: .infinity) }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(Format.duration(summary.totalTracked))
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .tracking(-0.5)
            Text("tracked")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            if let first = summary.blocks.first, let last = summary.blocks.last {
                Text("\(Format.clock(first.start)) – \(last.isRunning ? String(localized: "now") : Format.clock(last.end))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 4)
    }

    private var fullCards: [ProjectGroup] { summary.projects.filter { !$0.isCompact } }

    private var compactRows: [[ProjectGroup]] {
        let compact = summary.projects.filter(\.isCompact)
        return stride(from: 0, to: compact.count, by: 2).map { Array(compact[$0..<min($0 + 2, compact.count)]) }
    }
}

/// The day as a horizontal strip: colored blocks, an hour scale, and dashed gaps that open
/// "Add time" prefilled with that stretch.
struct DayTimeline: View {
    let summary: DaySummary
    let date: Date
    var onSelect: (Entry) -> Void
    @Environment(TrackingEngine.self) private var engine
    @Environment(AppSettings.self) private var settings
    @Environment(UICoordinator.self) private var ui
    @Environment(ContextSuggester.self) private var suggester
    @State private var hovered: String?

    private var isToday: Bool { Calendar.current.isDate(date, inSameDayAs: engine.now) }

    /// Work hours, widened to fit everything tracked, in whole hours.
    private var range: DateInterval {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        var start = day.addingTimeInterval(TimeInterval(settings.workStartMinutes * 60))
        var end = day.addingTimeInterval(TimeInterval(settings.workEndMinutes * 60))
        if let first = summary.blocks.first?.start { start = min(start, first) }
        if let last = summary.blocks.map(\.end).max() { end = max(end, last) }
        if isToday { end = max(end, engine.now) }
        start = cal.dateInterval(of: .hour, for: start)?.start ?? start
        end = cal.dateInterval(of: .hour, for: end.addingTimeInterval(-1))?.end ?? end
        return DateInterval(start: start, end: max(end, start.addingTimeInterval(3600)))
    }

    private var gaps: [DateInterval] {
        summary.untracked(day: date, now: engine.now, workStartMinutes: settings.workStartMinutes)
    }

    /// Meetings during `gap`, then the tasks of the blocks just before and after it.
    private func neighbours(of gap: DateInterval) -> [String] {
        let meetings = suggester.events(on: date, now: engine.now)
            .filter { $0.interval.intersects(gap) }
            .map(suggester.label(for:))
        return meetings + [summary.blocks.last { $0.end == gap.start }, summary.blocks.first { $0.start == gap.end }]
            .compactMap { $0?.entry.activity?.label }
    }

    @ViewBuilder
    private func gapMenu(_ gap: DateInterval) -> some View {
        if let before = summary.blocks.last(where: { $0.end == gap.start && !$0.isRunning }),
           let label = before.entry.activity?.label {
            Button("Extend \(label.asDisplayLabel) to \(Format.clock(gap.end))") { engine.extend(before.entry, over: gap) }
        }
        if let after = summary.blocks.first(where: { $0.start == gap.end }), let label = after.entry.activity?.label {
            Button("Start \(label.asDisplayLabel) at \(Format.clock(gap.start))") { engine.extend(after.entry, over: gap) }
        }
        Divider()
        Button("Add Time…") { ui.requestAddEntry(start: gap.start, end: gap.end, suggested: neighbours(of: gap)) }
    }

    var body: some View {
        let r = range
        let untracked = gaps.reduce(0) { $0 + $1.duration }
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let x = { (d: Date) -> CGFloat in CGFloat(d.timeIntervalSince(r.start) / r.duration) * geo.size.width }
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.fieldTint)
                    ForEach(gaps, id: \.start) { g in
                        let id = "gap-\(g.start.timeIntervalSince1970)"
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .foregroundStyle(hovered == id ? Theme.accent : Theme.textQuaternary.opacity(0.6))
                            .background(hovered == id ? Theme.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .overlay { if x(g.end) - x(g.start) > 22 { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(hovered == id ? Theme.accent : Theme.textQuaternary) } }
                            .frame(width: max(4, x(g.end) - x(g.start) - 2), height: 26)
                            .offset(x: x(g.start) + 1, y: 3)
                            .onHover { hovered = $0 ? id : nil }
                            .onTapGesture { ui.requestAddEntry(start: g.start, end: g.end, suggested: neighbours(of: g)) }
                            .contextMenu { gapMenu(g) }
                            .help("Untracked \(Format.timeRange(g.start, g.end)) (\(Format.duration(g.duration))) — click to fill, right-click to extend a neighbour")
                    }
                    ForEach(Array(summary.blocks.enumerated()), id: \.element.id) { index, b in
                        TimelineBlock(row: b, range: r, width: geo.size.width,
                                      lower: index > 0 ? summary.blocks[index - 1].end : r.start,
                                      upper: index + 1 < summary.blocks.count ? summary.blocks[index + 1].start : (isToday ? engine.now : r.end),
                                      hovered: $hovered, onSelect: onSelect)
                    }
                    if isToday, engine.now < r.end {
                        Rectangle().fill(Theme.accent).frame(width: 1.5, height: 32).offset(x: x(engine.now))
                    }
                }
            }
            .frame(height: 32)

            GeometryReader { geo in
                let hours = Int((r.duration / 3600).rounded())
                let step = hours > 12 ? 3 : (hours > 7 ? 2 : 1)
                ForEach(Array(stride(from: 0, through: hours, by: step)), id: \.self) { h in
                    Text(Format.clock(r.start.addingTimeInterval(TimeInterval(h * 3600))))
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textQuaternary)
                        .monospacedDigit()
                        .fixedSize()
                        .position(x: CGFloat(h) / CGFloat(max(hours, 1)) * geo.size.width, y: 6)
                }
            }
            .frame(height: 12)
            .padding(.horizontal, 12)

            if untracked >= 15 * 60 {
                Text(isToday
                     ? "\(Format.duration(untracked)) untracked so far · click a dashed gap to fill it, drag a block's edge to stretch it"
                     : "\(Format.duration(untracked)) untracked · click a dashed gap to fill it, drag a block's edge to stretch it")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.top, 2)
            }
        }
        .padding(12)
        .groupedCard()
    }
}

/// One block on the day timeline. Click to edit; drag an edge to resize, the middle to move
/// (a running block only moves its start); right-click to split, merge or delete.
private struct TimelineBlock: View {
    let row: EntryRow
    let range: DateInterval
    let width: CGFloat
    let lower: Date
    let upper: Date
    @Binding var hovered: String?
    var onSelect: (Entry) -> Void
    @Environment(TrackingEngine.self) private var engine
    @State private var drag: TimelineDrag?
    @State private var proposal: DateInterval?
    @State private var pointer: CGFloat = 0

    private static let edge: CGFloat = 6

    private func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(range.start) / range.duration) * width }
    private func date(atX local: CGFloat) -> Date {
        shown.start.addingTimeInterval(TimeInterval(local / max(width, 1)) * range.duration)
    }

    private var shown: DateInterval { proposal ?? DateInterval(start: row.start, end: max(row.start, row.end)) }
    private var blockWidth: CGFloat { max(3, x(shown.end) - x(shown.start) - 1) }

    private func mode(at local: CGFloat) -> TimelineDrag.Mode? {
        let edge = min(Self.edge, blockWidth / 3)
        if local <= edge { return .start }
        if row.isRunning { return nil }
        if local >= blockWidth - edge { return .end }
        return .move
    }

    var body: some View {
        let id = "\(row.id)"
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Color(hex: row.colorHex).opacity(hovered == id || drag != nil ? 1 : 0.85))
            .overlay(alignment: .trailing) {
                if row.isRunning { PulsingDot(color: .white, size: 6).padding(.trailing, 4) }
            }
            .overlay(alignment: .top) {
                if let proposal {
                    Text(Format.timeRange(proposal.start, proposal.end))
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .fixedSize()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .offset(y: -20)
                }
            }
            .frame(width: blockWidth, height: 26)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    pointer = p.x
                    hovered = id
                    (mode(at: p.x) == .move || mode(at: p.x) == nil ? NSCursor.arrow : NSCursor.resizeLeftRight).set()
                case .ended:
                    if hovered == id { hovered = nil }
                    if drag == nil { NSCursor.arrow.set() }
                }
            }
            .gesture(DragGesture(minimumDistance: 3)
                .onChanged { value in
                    if drag == nil {
                        guard let mode = mode(at: value.startLocation.x) else { return }
                        drag = TimelineDrag(mode: mode, start: row.start, end: row.end, lower: lower, upper: upper)
                    }
                    proposal = drag?.proposal(delta: TimeInterval(value.translation.width / max(width, 1)) * range.duration)
                }
                .onEnded { _ in
                    if let proposal, proposal.start != row.start || proposal.end != row.end {
                        engine.setInterval(row.entry, start: proposal.start, end: proposal.end)
                    }
                    drag = nil
                    proposal = nil
                    NSCursor.arrow.set()
                })
            .onTapGesture { onSelect(row.entry) }
            .contextMenu { menu }
            .offset(x: x(shown.start), y: 3)
            .help("\(row.entry.activity?.label.asDisplayLabel ?? row.name) · \(Format.timeRange(row.start, row.end)) · \(Format.duration(row.total))")
    }

    @ViewBuilder private var menu: some View {
        let splitAt = TimelineDrag.snapped(date(atX: pointer))
        Button("Edit…") { onSelect(row.entry) }
        if splitAt.timeIntervalSince(row.start) >= 60, row.end.timeIntervalSince(splitAt) >= 60 {
            Button("Split at \(Format.clock(splitAt))") { engine.split(row.entry, at: splitAt) }
        }
        if let previous = engine.mergeCandidate(before: row.entry), let end = previous.end {
            Button("Merge with \(Format.timeRange(previous.start, end))") { engine.merge(previous, row.entry) }
        }
        Divider()
        Button("Delete", role: .destructive) { engine.deleteEntry(row.entry) }
    }
}

/// "Entry deleted · Undo", shown for a few seconds after a delete.
struct UndoBanner: View {
    @Environment(TrackingEngine.self) private var engine

    var body: some View {
        if let deleted = engine.recentlyDeleted {
            HStack(spacing: 12) {
                Image(systemName: "trash").foregroundStyle(Theme.textTertiary)
                Text("Deleted \(deleted.label.asDisplayLabel) (\(Format.duration(deleted.duration)))")
                    .lineLimit(1)
                Button("Undo") { engine.undo() }
                    .buttonStyle(.link)
                    .help("⌘Z")
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: deleted) {
                try? await Task.sleep(for: .seconds(8))
                if engine.recentlyDeleted == deleted { withAnimation { engine.forgetDeleted() } }
            }
        }
    }
}
