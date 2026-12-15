import SwiftUI
import SwiftData

struct WeekRow: Identifiable {
    let id: PersistentIdentifier
    let entry: Entry
    let label: String
    let colorHex: String
    let start: Date
    let end: Date
    let total: TimeInterval
}

struct WeekDay: Identifiable {
    let id: Date
    let date: Date
    let total: TimeInterval
    let rows: [WeekRow]
}

struct WeekModel {
    let days: [WeekDay]
    /// Per-project totals for the week, largest first.
    let projects: [ProjectTotal]
    let total: TimeInterval
    /// Every day of the week, for the timesheet grid.
    let weekDays: [Date]
    /// Reported time per project per day.
    let cells: [Totals.Key: TimeInterval]
    var isEmpty: Bool { days.isEmpty }

    /// The grid as tab-separated text (`h:mm`), for pasting into a timesheet or spreadsheet.
    var timesheetText: String {
        var lines = [([String(localized: "Project")] + weekDays.map(Format.weekdayShort) + [String(localized: "Total")]).joined(separator: "\t")]
        for p in projects {
            let row = weekDays.map { Format.durationCompact(cells[Totals.Key(project: p.id, day: $0)] ?? 0) }
            lines.append(([p.name] + row + [Format.durationCompact(p.seconds)]).joined(separator: "\t"))
        }
        let totals = weekDays.map { d in Format.durationCompact(days.first { $0.date == d }?.total ?? 0) }
        lines.append(([String(localized: "Total")] + totals + [Format.durationCompact(total)]).joined(separator: "\t"))
        return lines.joined(separator: "\n") + "\n"
    }

    static func build(entries: [Entry], weekDate: Date, now: Date, step: TimeInterval) -> WeekModel {
        let cal = Calendar.current
        let interval = Format.weekInterval(weekDate)
        let completed = entries.filter { interval.contains($0.start) }

        var byDay: [Date: [WeekRow]] = [:]
        var byProject: [PersistentIdentifier: ProjectTotal] = [:]
        let reported = Totals.byProjectDay(completed, now: now, step: step)
        for entry in completed {
            guard let activity = entry.activity, let project = activity.project else { continue }
            let end = entry.end ?? now
            let dayStart = cal.startOfDay(for: entry.start)
            let row = WeekRow(
                id: entry.persistentModelID, entry: entry, label: activity.label,
                colorHex: project.colorHex, start: entry.start, end: end,
                total: entry.duration(asOf: now)
            )
            byDay[dayStart, default: []].append(row)
            let id = project.persistentModelID
            byProject[id] = ProjectTotal(id: id, name: project.name, colorHex: project.colorHex, seconds: 0)
        }
        for (key, seconds) in reported {
            guard let id = key.project, let p = byProject[id] else { continue }
            byProject[id] = ProjectTotal(id: id, name: p.name, colorHex: p.colorHex, seconds: p.seconds + seconds)
        }

        let days = byDay.map { dayStart, rows -> WeekDay in
            let sorted = rows.sorted { $0.start < $1.start }
            let total = reported.filter { $0.key.day == dayStart }.values.reduce(0, +)
            return WeekDay(id: dayStart, date: dayStart, total: total, rows: sorted)
        }
        .sorted { $0.date < $1.date }

        let weekDays = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: interval.start) }
        return WeekModel(days: days, projects: byProject.values.sorted { $0.seconds > $1.seconds },
                         total: days.reduce(0) { $0 + $1.total }, weekDays: weekDays, cells: reported)
    }
}

/// This Week (2a detail): the selected week grouped by day. Navigation lives in the toolbar.
struct WeekView: View {
    let weekDate: Date
    @Environment(TrackingEngine.self) private var engine
    @Environment(UICoordinator.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Query private var entries: [Entry]
    @State private var editing: Entry?

    init(weekDate: Date) {
        self.weekDate = weekDate
        _entries = Query(filter: Entry.starting(in: Format.weekInterval(weekDate)), sort: \Entry.start)
    }

    var body: some View {
        let model = WeekModel.build(entries: entries, weekDate: weekDate, now: engine.now, step: settings.roundingStep)
        Group {
            if model.isEmpty {
                empty
            } else {
                ScrollView {
                    WeekContent(model: model, now: engine.now, onSelect: { editing = $0 },
                                onOpenDay: { day in
                                    ui.selectedDate = day
                                    ui.selection = .today
                                })
                        .padding(.horizontal, 20)
                        .padding(.vertical, 18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.contentBackground)
        .sheet(item: $editing) { EntryEditorView(entry: $0) }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 34))
                .foregroundStyle(Theme.textQuaternary)
            Text("No time tracked this week")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(Format.weekSubtitle(weekDate))
                .font(.system(size: 13))
                .foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The scrollable body of This Week, extracted so it renders outside a ScrollView.
struct WeekContent: View {
    enum Layout: String { case days, timesheet }

    let model: WeekModel
    let now: Date
    var onSelect: (Entry) -> Void = { _ in }
    var onOpenDay: (Date) -> Void = { _ in }
    @AppStorage("weekLayout") private var layout: Layout = .days

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(Format.duration(model.total))
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                    .tracking(-0.5)
                Text("this week")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Picker("Layout", selection: $layout) {
                    Text("Days").tag(Layout.days)
                    Text("Timesheet").tag(Layout.timesheet)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 4)

            switch layout {
            case .days:
                if model.projects.count > 1 { WeekProjectsCard(projects: model.projects, total: model.total) }
                ForEach(model.days) { day in
                    DayCard(day: day, now: now, onSelect: onSelect, onOpen: { onOpenDay(day.date) })
                }
            case .timesheet:
                TimesheetCard(model: model, now: now, onOpenDay: onOpenDay)
            }
        }
    }
}

/// The week as a grid: one row per project, one column per day, totals on the edges.
private struct TimesheetCard: View {
    let model: WeekModel
    let now: Date
    var onOpenDay: (Date) -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Grid(alignment: .trailing, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    ForEach(model.weekDays, id: \.self) { day in
                        Button { onOpenDay(day) } label: {
                            Text(Format.weekdayShort(day))
                                .fontWeight(Calendar.current.isDate(day, inSameDayAs: now) ? .bold : .semibold)
                                .foregroundStyle(Calendar.current.isDate(day, inSameDayAs: now) ? Theme.accent : Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("Open \(Format.longDate(day))")
                        .frame(minWidth: 54, alignment: .trailing)
                    }
                    Text("Total").fontWeight(.semibold).foregroundStyle(Theme.textSecondary).frame(minWidth: 62, alignment: .trailing)
                }
                .padding(.vertical, 9)
                ForEach(model.projects) { p in
                    Divider().gridCellColumns(9)
                    GridRow {
                        HStack(spacing: 7) {
                            ColorSwatch(hex: p.colorHex, size: 9)
                            Text(p.name).lineLimit(1)
                        }
                        ForEach(model.weekDays, id: \.self) { day in
                            cell(model.cells[Totals.Key(project: p.id, day: day)] ?? 0)
                        }
                        cell(p.seconds).fontWeight(.semibold)
                    }
                    .padding(.vertical, 8)
                }
                Divider().gridCellColumns(9)
                GridRow {
                    Text("Total").fontWeight(.semibold)
                    ForEach(model.weekDays, id: \.self) { day in
                        cell(model.days.first { $0.date == day }?.total ?? 0).fontWeight(.semibold)
                    }
                    cell(model.total).fontWeight(.bold)
                }
                .padding(.vertical, 9)
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 14)
            Hairline(color: Theme.stroke)
            HStack {
                Spacer()
                Button(copied ? "Copied" : "Copy as Table") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.timesheetText, forType: .string)
                    copied = true
                }
                .controlSize(.small)
                .help("Tab-separated, ready to paste into a spreadsheet or timesheet")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .groupedCard()
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func cell(_ seconds: TimeInterval) -> some View {
        Text(seconds > 0 ? Format.durationCompact(seconds) : "–")
            .monospacedDigit()
            .foregroundStyle(seconds > 0 ? Theme.textPrimary : Theme.textQuaternary)
            .frame(minWidth: 54, alignment: .trailing)
    }
}

/// The week split by project: one proportional bar and a total per project.
private struct WeekProjectsCard: View {
    let projects: [ProjectTotal]
    let total: TimeInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(projects) { p in
                        Rectangle()
                            .fill(Color(hex: p.colorHex))
                            .frame(width: max(2, (geo.size.width - CGFloat(projects.count - 1) * 2) * p.seconds / max(total, 1)))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .frame(height: 8)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(projects) { p in
                    HStack(spacing: 7) {
                        ColorSwatch(hex: p.colorHex, size: 9)
                        Text(p.name)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        Text(Format.duration(p.seconds))
                            .fontWeight(.medium)
                            .foregroundStyle(Theme.textPrimary)
                            .monospacedDigit()
                    }
                    .font(.system(size: 12))
                }
            }
        }
        .padding(14)
        .groupedCard()
    }
}

private struct DayCard: View {
    let day: WeekDay
    let now: Date
    var onSelect: (Entry) -> Void
    var onOpen: () -> Void
    @State private var hoveringHeader = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(Format.weekdayShort(day.date))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(Format.monthDay(day.date))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                if Calendar.current.isDate(day.date, inSameDayAs: now) {
                    Text("Today")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Theme.accentTint, in: Capsule())
                }
                Text(Format.duration(day.total))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .opacity(hoveringHeader ? 1 : 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(hoveringHeader ? Theme.accent.opacity(0.06) : Theme.cardHeaderBackground)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .onHover { hoveringHeader = $0 }
            .help("Open \(Format.longDate(day.date))")
            Hairline(color: Theme.stroke)

            ForEach(Array(day.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Hairline() }
                WeekEntryRow(row: row, onEdit: { onSelect(row.entry) })
            }
        }
        .groupedCard()
    }
}

private struct WeekEntryRow: View {
    let row: WeekRow
    let onEdit: () -> Void
    @State private var expanded = false
    @State private var hovering = false

    var body: some View {
        let note = row.entry.trimmedNote
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ColorSwatch(hex: row.colorHex, size: 9)
                Text(row.entry.isRunning ? String(localized: "\(Format.clock(row.start)) – now") : Format.timeRange(row.start, row.end))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
                    .frame(width: 108, alignment: .leading)
                Text(row.label.asDisplayLabel)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if row.entry.isRunning { PulsingDot(size: 6) }
                Text(Format.duration(row.total))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(row.entry.isRunning ? Theme.accent : Theme.textPrimary)
                    .monospacedDigit()
                if note != nil { DisclosureChevron(expanded: $expanded) }
            }
            .padding(.leading, 14)
            .padding(.trailing, note != nil ? 8 : 14)
            .padding(.vertical, 9)
            .background(hovering ? Theme.accent.opacity(0.06) : .clear)
            .contentShape(Rectangle())
            .onTapGesture { onEdit() }
            .onHover { hovering = $0 }

            if let note, expanded {
                EntryNoteView(note: note, leadingInset: 33)
            }
        }
    }
}
