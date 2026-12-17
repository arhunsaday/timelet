import AppKit
import Foundation
import SwiftData
import Observation
import OSLog

/// The seam between UI and storage: views talk to tracking only through this protocol,
/// so a networked store could replace `TrackingEngine` later without UI changes.
@MainActor
protocol TrackingStore: AnyObject {
    var runningEntry: Entry? { get }
    var isPaused: Bool { get }
    var now: Date { get }
    var currentActivity: Activity? { get }
    var lastActivityLabel: String? { get }
    var elapsed: TimeInterval { get }

    func track(_ text: String, note: String?)
    func continuePrevious()
    func addEntry(text: String, start: Date, end: Date, note: String?)
    func updateEntry(_ entry: Entry, text: String, start: Date, end: Date, note: String?)
    func deleteEntry(_ entry: Entry)
    func togglePause()
    func stopTracking()
    func suggestions(matching query: String, limit: Int) -> [TaskSuggestion]
    func projectColorHex(named name: String) -> String?
}

@Observable
@MainActor
final class TrackingEngine: TrackingStore {

    private(set) var runningEntry: Entry?
    private(set) var isPaused = false
    private(set) var now: Date
    private(set) var lastActivityLabel: String?
    /// While set (and in the future), scheduled check-ins are suppressed.
    private(set) var snoozedUntil: Date?
    /// When the next scheduled check-in is due. Moves forward on every check-in.
    private(set) var nextAskAt: Date?
    /// The last check-in: an answer, a dismissal, or a reminder left to fade away.
    @ObservationIgnored private var lastCheckInAt: Date
    /// An away period (idle, sleep, lock, app closed) waiting for the user to log or discard it.
    private(set) var pendingAway: DateInterval?

    /// UI hooks (wired to the check-in panel by the app).
    @ObservationIgnored var onAskDue: (() -> Void)?
    @ObservationIgnored var onAwayReturn: ((TimeInterval) -> Void)?
    /// Done for Today was chosen: the app opens the day's review.
    @ObservationIgnored var onDoneForToday: (() -> Void)?
    /// While this returns true, scheduled check-ins wait (a focus session is running).
    @ObservationIgnored var asksSuppressed: () -> Bool = { false }
    /// Injectable for tests.
    @ObservationIgnored var idleSeconds: () -> TimeInterval = IdleMonitor.idleSeconds

    @ObservationIgnored let context: ModelContext
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var awayStart: Date?
    /// The task that was running when the pending away period began.
    private(set) var pendingResumeLabel: String?
    /// Why the last save failed, until a save succeeds again.
    private(set) var saveError: String?
    /// Bumped after every save, undo and redo, so caches built from the store can refresh.
    private(set) var revision = 0

    /// Undo for edits to recorded time (adding, editing, splitting, merging and deleting blocks)
    /// and to a project's name, color and archive state. Tracking itself (start, switch, pause,
    /// away) happens in real time and is not undoable; merging or deleting projects and moving
    /// tasks are confirmed instead and clear the history.
    ///
    /// SwiftData's own undo restores deleted models without their values, so each step records
    /// the blocks it touched as values and puts them back.
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private var boxes: [ObjectIdentifier: EntryBox] = [:]
    @ObservationIgnored private var suggestionCache: [TaskSuggestion]?
    @ObservationIgnored private var colorCache: [String: String]?
    @ObservationIgnored private var lastHeartbeat: Date = .distantPast
    @ObservationIgnored private var lastSlowTick: Date = .distantPast

    /// Gaps longer than this (or crossing midnight) end the task instead of offering to resume it.
    static let longAway: TimeInterval = 4 * 3600
    static let heartbeatKey = "lastHeartbeat"

    var isSnoozed: Bool { (snoozedUntil ?? .distantPast) > now }
    var currentActivity: Activity? { runningEntry?.activity }
    var elapsed: TimeInterval { runningEntry.map { max(0, now.timeIntervalSince($0.start)) } ?? 0 }
    var isTracking: Bool { runningEntry != nil && !isPaused }

    init(context: ModelContext, settings: AppSettings, clock: @escaping () -> Date = { .now },
         defaults: UserDefaults = .standard, startTimers: Bool = true) {
        self.context = context
        self.settings = settings
        self.clock = clock
        self.defaults = defaults
        self.now = clock()
        self.lastCheckInAt = clock()
        recoverOnLaunch()
        markCheckedIn()
        // Every step is grouped explicitly (`recordUndo`), so steps never merge within a run-loop pass.
        undoManager.groupsByEvent = false
        if startTimers {
            startTicker()
            observeSystem()
        }
    }

    // MARK: - Tracking

    /// Starts `text` (`Project:Activity`, optionally "20m ago" / "since 14:30"), ending whatever
    /// was running at that moment. The same task just keeps running (and takes the note).
    func track(_ text: String, note: String? = nil) {
        untracked { trackNow(text, note: note, atCheckIn: false) }
    }

    /// `track`, answering a scheduled check-in: with `splitsTimeAtCheckIn`, a new task without a
    /// typed time takes over halfway between the previous check-in and now.
    func answerCheckIn(_ text: String, note: String? = nil) {
        untracked { trackNow(text, note: note, atCheckIn: true) }
    }

    private func trackNow(_ text: String, note: String?, atCheckIn: Bool) {
        let t = clock()
        now = t
        let previousCheckIn = lastCheckInAt
        let parsed = EntryParser.checkIn(text, now: t)
        let activity = findOrCreateActivity(named: parsed.activity, in: findOrCreateProject(named: parsed.project))
        let note = Self.cleaned(note)
        markCheckedIn()
        isPaused = false

        if let running = runningEntry, running.activity?.persistentModelID == activity.persistentModelID {
            if let note { running.note = note }
            return
        }

        var start = min(parsed.start ?? t, t)
        if let running = runningEntry {
            if atCheckIn, parsed.start == nil, settings.splitsTimeAtCheckIn {
                let from = max(running.start, previousCheckIn)
                start = from.addingTimeInterval(t.timeIntervalSince(from) / 2)
            }
            if start <= running.start.addingTimeInterval(30) {
                context.delete(running) // the backdated task replaces the one that barely started
            } else {
                running.end = start
            }
            runningEntry = nil
        }
        // Never overlap a completed block.
        if let floor = latestCompletedEnd(before: t), start < floor { start = floor }
        open(activity, at: start, note: note)
    }

    /// Keeps the current task, resumes after a pause, or restarts the last task.
    func continuePrevious() {
        markCheckedIn()
        if isPaused { resume(); return }
        if runningEntry == nil, let label = lastActivityLabel { track(label) }
    }

    /// Starts an earlier entry's task again, now.
    func resume(_ entry: Entry) {
        guard let label = entry.activity?.label else { return }
        track(label)
    }

    func togglePause() { isPaused ? resume() : pause() }

    func pause() {
        guard runningEntry != nil else { return }
        untracked {
            close(at: clock())
            isPaused = true
        }
    }

    func resume() {
        isPaused = false
        markCheckedIn()
        if let label = lastActivityLabel { track(label) }
    }

    func stopTracking() {
        untracked {
            close(at: clock())
            isPaused = false
            markCheckedIn()
        }
    }

    /// Stops and stays quiet until the next working day.
    func doneForToday() {
        stopTracking()
        snoozedUntil = nextWorkStart(after: clock())
        onDoneForToday?()
    }

    // MARK: - Entries

    func addEntry(text: String, start: Date, end: Date, note: String?) {
        guard end > start else { return }
        undoable("Add Time", affecting: []) {
            let (p, a) = EntryParser.splitLabel(text)
            let activity = findOrCreateActivity(named: a, in: findOrCreateProject(named: p))
            let entry = Entry(start: start, end: end, activity: activity, note: Self.cleaned(note))
            context.insert(entry)
            return [entry]
        }
    }

    /// Edit a block: reassign its activity/group, adjust its interval, and set its note.
    func updateEntry(_ entry: Entry, text: String, start: Date, end: Date, note: String?) {
        undoable("Edit Entry", affecting: [entry]) {
            let (p, a) = EntryParser.splitLabel(text)
            entry.activity = findOrCreateActivity(named: a, in: findOrCreateProject(named: p))
            entry.start = start
            if entry.end != nil { entry.end = max(start, end) }
            entry.note = Self.cleaned(note)
            if entry.persistentModelID == runningEntry?.persistentModelID { lastActivityLabel = entry.activity?.label }
            return []
        }
    }

    /// Moves or resizes a block, e.g. by dragging it on the timeline. A running block keeps
    /// running: only its start moves.
    func setInterval(_ entry: Entry, start: Date, end: Date) {
        guard entry.end == nil || end > start else { return }
        let resized = entry.end.map { end.timeIntervalSince(start) != $0.timeIntervalSince(entry.start) } ?? true
        undoable(resized ? "Resize Entry" : "Move Entry", affecting: [entry]) {
            entry.start = min(start, clock())
            if entry.end != nil { entry.end = end }
            return []
        }
    }

    /// Stretches a block over the untracked `gap` next to it: a block ending where the gap starts
    /// now ends where it ends; a block starting where the gap ends now starts where it starts.
    func extend(_ entry: Entry, over gap: DateInterval) {
        guard entry.end == gap.start || entry.start == gap.end else { return }
        undoable("Extend Entry", affecting: [entry]) {
            if entry.end == gap.start { entry.end = gap.end } else { entry.start = gap.start }
            return []
        }
    }

    /// Cuts a block in two at `date`, both halves on the same task with the same note.
    func split(_ entry: Entry, at date: Date) {
        let end = entry.end ?? clock()
        guard date.timeIntervalSince(entry.start) >= 60, end.timeIntervalSince(date) >= 60 else { return }
        undoable("Split Entry", affecting: [entry]) {
            let half: Entry
            if entry.end == nil {
                // The running block keeps running as the second half.
                half = Entry(start: entry.start, end: date, activity: entry.activity, note: entry.note)
                entry.start = date
            } else {
                half = Entry(start: date, end: end, activity: entry.activity, note: entry.note)
                entry.end = date
            }
            context.insert(half)
            return [half]
        }
    }

    /// Joins two blocks of the same task into one spanning both (and the gap between them).
    /// The later block is kept, so a running block keeps running; notes are combined.
    func merge(_ a: Entry, _ b: Entry) {
        guard a.persistentModelID != b.persistentModelID,
              a.activity?.persistentModelID == b.activity?.persistentModelID else { return }
        let (earlier, later) = a.start <= b.start ? (a, b) : (b, a)
        guard earlier.end != nil else { return }
        undoable("Merge Entries", affecting: [earlier, later]) {
            later.start = earlier.start
            later.note = Self.cleaned([earlier.trimmedNote, later.trimmedNote].compactMap { $0 }.joined(separator: "\n"))
            context.delete(earlier)
            return []
        }
    }

    /// The block of the same task just before `entry` on the same day, with nothing in between.
    func mergeCandidate(before entry: Entry) -> Entry? {
        let day = Format.dayInterval(entry.start)
        guard let previous = entries(in: day).last(where: { $0.start < entry.start && $0.persistentModelID != entry.persistentModelID }),
              previous.end != nil,
              previous.activity?.persistentModelID == entry.activity?.persistentModelID else { return nil }
        return previous
    }

    func deleteEntry(_ entry: Entry) {
        // A running block is stopped first, so Undo brings it back as a finished block.
        if entry.persistentModelID == runningEntry?.persistentModelID {
            untracked { close(at: clock()) }
            guard entry.modelContext != nil, !entry.isDeleted else { return } // it was only seconds long
        }
        let deleted = entry.activity.map { DeletedEntry(label: $0.label, duration: entry.duration(asOf: clock())) }
        undoable("Delete Entry", affecting: [entry]) {
            context.delete(entry)
            return []
        }
        recentlyDeleted = deleted
    }

    /// The last deleted block, kept briefly so the UI can offer Undo.
    struct DeletedEntry: Equatable {
        let id = UUID()
        let label: String
        let duration: TimeInterval
    }

    private(set) var recentlyDeleted: DeletedEntry?

    func forgetDeleted() { recentlyDeleted = nil }

    // MARK: - Undo

    var canUndo: Bool { _ = revision; return undoManager.canUndo }
    var canRedo: Bool { _ = revision; return undoManager.canRedo }
    var undoTitle: String { _ = revision; return undoManager.undoMenuItemTitle }
    var redoTitle: String { _ = revision; return undoManager.redoMenuItemTitle }

    func undo() { if undoManager.canUndo { undoManager.undo() } }
    func redo() { if undoManager.canRedo { undoManager.redo() } }

    /// One block across undo and redo: restoring a deleted block makes a new `Entry`.
    private final class EntryBox {
        var entry: Entry?
        init(_ entry: Entry) { self.entry = entry }
        var live: Entry? { entry.flatMap { $0.modelContext != nil && !$0.isDeleted ? $0 : nil } }
    }

    private struct EntryState {
        let label: String
        let start: Date
        let end: Date?
        let note: String?
    }

    /// A block before and after an edit; `nil` means it did not exist.
    private struct EntryChange {
        let box: EntryBox
        let before: EntryState?
        let after: EntryState?
    }

    private func box(for entry: Entry) -> EntryBox {
        if let box = boxes[ObjectIdentifier(entry)] { return box }
        let box = EntryBox(entry)
        boxes[ObjectIdentifier(entry)] = box
        return box
    }

    private func state(of entry: Entry) -> EntryState {
        EntryState(label: entry.activity?.label ?? "\(EntryParser.defaultProject):Untitled",
                   start: entry.start, end: entry.end, note: entry.note)
    }

    /// Runs an edit to recorded time that touches `entries` and returns the blocks it created,
    /// then saves it as one undoable step called `name`.
    private func undoable(_ name: LocalizedStringResource, affecting entries: [Entry], _ body: () -> [Entry]) {
        recentlyDeleted = nil
        let before = entries.map { (box(for: $0), state(of: $0)) }
        let created = body()
        let changes = before.map { box, state in EntryChange(box: box, before: state, after: box.live.map(self.state(of:))) }
            + created.map { EntryChange(box: box(for: $0), before: nil, after: state(of: $0)) }
        save()
        register(changes, name: name)
    }

    private func register(_ changes: [EntryChange], name: LocalizedStringResource) {
        recordUndo(name) { engine in
            engine.apply(changes.map { EntryChange(box: $0.box, before: $0.after, after: $0.before) }, name: name)
        }
    }

    /// Registers `handler` as the way back from the step just done, as its own group (outside
    /// an undo or redo, which group themselves).
    private func recordUndo(_ name: LocalizedStringResource, _ handler: @escaping @MainActor (TrackingEngine) -> Void) {
        let grouped = !undoManager.isUndoing && !undoManager.isRedoing
        if grouped { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { engine in MainActor.assumeIsolated { handler(engine) } }
        undoManager.setActionName(String(localized: name))
        if grouped { undoManager.endUndoGrouping() }
        revision += 1
    }

    /// Puts every block in `changes` in its `after` state, and registers the way back.
    private func apply(_ changes: [EntryChange], name: LocalizedStringResource) {
        recentlyDeleted = nil
        untracked {
            for change in changes {
                guard let target = change.after else {
                    if let entry = change.box.live { context.delete(entry) }
                    continue
                }
                if let entry = change.box.live {
                    if entry.activity?.label != target.label { entry.activity = activity(for: target.label) }
                    entry.start = target.start
                    // A block is never reopened: the running one is the engine's to manage.
                    if let end = target.end, entry.end != nil { entry.end = end }
                    entry.note = target.note
                } else {
                    let entry = Entry(start: target.start, end: target.end ?? target.start, activity: activity(for: target.label), note: target.note)
                    context.insert(entry)
                    change.box.entry = entry
                    boxes[ObjectIdentifier(entry)] = change.box
                }
            }
            if let running = runningEntry, running.modelContext == nil || running.isDeleted { runningEntry = nil }
        }
        register(changes, name: name)
    }

    private func activity(for label: String) -> Activity {
        let (p, a) = EntryParser.splitLabel(label)
        return findOrCreateActivity(named: a, in: findOrCreateProject(named: p))
    }

    /// A change the history cannot express happened: earlier steps no longer apply.
    private func clearHistory() {
        undoManager.removeAllActions()
        boxes.removeAll()
        revision += 1
    }

    // MARK: - Projects

    /// The other project already called `name`, if any: renaming onto it merges the two.
    func project(named name: String, otherThan project: Project) -> Project? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ((try? context.fetch(FetchDescriptor<Project>())) ?? []).first {
            $0.persistentModelID != project.persistentModelID && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    /// Renames a project, or merges it into the project that already has that name.
    func renameProject(_ project: Project, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let target = self.project(named: trimmed, otherThan: project) {
            mergeProject(project, into: target)
            return
        }
        guard trimmed != project.name else { return }
        let old = project.name
        project.name = trimmed
        refreshLabels()
        save()
        recordUndo("Rename Project") { engine in
            if project.modelContext != nil { engine.renameProject(project, to: old) }
        }
    }

    /// Moves every task and block of `source` into `target`, then removes `source`. Tasks with
    /// the same name are joined.
    func mergeProject(_ source: Project, into target: Project) {
        guard source.persistentModelID != target.persistentModelID else { return }
        untracked {
            for activity in source.activities {
                move(activity, into: target, named: activity.name)
            }
            if target.isArchived && !source.isArchived { target.isArchived = false }
            context.delete(source)
            refreshLabels()
        }
        clearHistory()
    }

    /// Renames a task, moves it to another project (`Project: task`), or joins it with the task
    /// that already has that label.
    func renameActivity(_ activity: Activity, to label: String) {
        let (p, a) = EntryParser.splitLabel(label)
        guard let source = activity.project else { return }
        let same = source.name.localizedCaseInsensitiveCompare(p) == .orderedSame
        guard !(same && activity.name == a) else { return }
        untracked {
            let target = same ? source : findOrCreateProject(named: p)
            move(activity, into: target, named: a)
            refreshLabels()
        }
        clearHistory()
    }

    private func move(_ activity: Activity, into project: Project, named name: String) {
        if let existing = project.activities.first(where: {
            $0.persistentModelID != activity.persistentModelID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) {
            for entry in activity.entries { entry.activity = existing }
            context.delete(activity)
        } else {
            activity.name = name
            activity.project = project
        }
    }

    /// Keeps the remembered labels in step with renamed or merged projects and tasks.
    private func refreshLabels() {
        if let label = runningEntry?.activity?.label { lastActivityLabel = label }
        if let label = pendingResumeLabel, findActivity(label) == nil { pendingResumeLabel = nil }
        if let label = lastActivityLabel, runningEntry == nil, findActivity(label) == nil {
            lastActivityLabel = latestEntry()?.activity?.label
        }
    }

    func setProjectColor(_ project: Project, hex: String) {
        guard project.colorHex != hex else { return }
        let old = project.colorHex
        project.colorHex = hex
        save()
        recordUndo("Change Color") { engine in
            if project.modelContext != nil { engine.setProjectColor(project, hex: old) }
        }
    }

    func setProjectArchived(_ project: Project, _ archived: Bool) {
        guard project.isArchived != archived else { return }
        project.isArchived = archived
        save()
        recordUndo(archived ? "Archive Project" : "Unarchive Project") { engine in
            if project.modelContext != nil { engine.setProjectArchived(project, !archived) }
        }
    }

    func deleteProject(_ project: Project) {
        if runningEntry?.activity?.project?.persistentModelID == project.persistentModelID {
            runningEntry = nil
            isPaused = false
        }
        if let label = lastActivityLabel,
           EntryParser.splitLabel(label).project.caseInsensitiveCompare(project.name) == .orderedSame {
            lastActivityLabel = nil
        }
        untracked { context.delete(project) } // cascades to activities + entries
        clearHistory()
    }

    // MARK: - Check-in schedule

    /// The user just answered (or the panel was dismissed): next ask is one interval away.
    func markCheckedIn() {
        lastCheckInAt = clock()
        nextAskAt = clock().addingTimeInterval(TimeInterval(max(1, settings.askIntervalMinutes) * 60))
    }

    /// Call when the interval setting changes.
    func rescheduleAskTimer() { markCheckedIn() }

    func snooze(for seconds: TimeInterval) { snoozedUntil = clock().addingTimeInterval(seconds) }

    func snoozeUntilEndOfDay() {
        snoozedUntil = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: clock())
    }

    func resumeAsking() {
        snoozedUntil = nil
        markCheckedIn()
    }

    /// Whether a scheduled check-in would show right now.
    var canAsk: Bool {
        !isPaused && !isSnoozed && !quietForFocus && pendingAway == nil && !asksSuppressed() && settings.isWorkTime(now)
    }

    /// Set by Timelet's Focus filter (System Settings › Focus) while a Focus asks for quiet.
    var quietForFocus = false

    // MARK: - Away periods (idle, sleep, lock, quit)

    /// Logs the away period as `text`, then resumes the task that was running before.
    func logAway(as text: String, note: String?) {
        if let away = pendingAway {
            untracked {
                let (p, a) = EntryParser.splitLabel(text)
                let activity = findOrCreateActivity(named: a, in: findOrCreateProject(named: p))
                context.insert(Entry(start: away.start, end: away.end, activity: activity, note: Self.cleaned(note)))
            }
        }
        finishAway(resume: true)
    }

    /// Leaves the away period untracked. `resume` restarts the previous task from now.
    func finishAway(resume: Bool) {
        let label = pendingResumeLabel
        pendingAway = nil
        pendingResumeLabel = nil
        if resume, let label { track(label) } else { markCheckedIn() }
    }

    func checkIdle() {
        let t = clock()
        guard settings.idleDetectionEnabled, runningEntry != nil, !isPaused, pendingAway == nil else {
            awayStart = nil
            return
        }
        let idle = idleSeconds()
        if idle >= TimeInterval(settings.idleThresholdMinutes * 60) {
            if awayStart == nil { awayStart = t.addingTimeInterval(-idle) }
        } else if let start = awayStart {
            awayStart = nil
            returnFromAway(since: start, at: t)
        }
    }

    /// The machine went to sleep, the screen locked, or the display slept.
    func noteAway() {
        guard settings.idleDetectionEnabled, runningEntry != nil, awayStart == nil else { return }
        awayStart = clock()
    }

    /// Woke up / unlocked: the gap is handled like idle time if it was long enough.
    func noteBack() {
        guard let start = awayStart else { return }
        let t = clock()
        guard t.timeIntervalSince(start) >= TimeInterval(settings.idleThresholdMinutes * 60) else { return }
        awayStart = nil
        returnFromAway(since: start, at: t)
    }

    private func returnFromAway(since start: Date, at t: Date) {
        guard let entry = runningEntry else { return }
        let from = max(entry.start, start)
        let away = t.timeIntervalSince(from)
        guard away >= 60 else { return }
        let label = entry.activity?.label ?? lastActivityLabel

        // Carve the away period out of the running block.
        untracked {
            if from.timeIntervalSince(entry.start) < 60 { context.delete(entry) } else { entry.end = from }
            runningEntry = nil
            lastActivityLabel = label
            now = t
        }

        if away >= Self.longAway || !Calendar.current.isDate(from, inSameDayAs: t) {
            // Overnight / long break: stay stopped; the next check-in asks fresh.
            nextAskAt = t
        } else if isSnoozed {
            if let label { track(label) }
        } else {
            pendingAway = DateInterval(start: from, end: t)
            pendingResumeLabel = label
            onAwayReturn?(away)
        }
    }

    /// Shows the "welcome back" prompt for an away period found at launch.
    func presentPendingAwayIfNeeded() {
        guard let away = pendingAway else { return }
        onAwayReturn?(away.duration)
    }

    // MARK: - Lookups

    /// Every non-archived task, with how recently and how often it was used.
    /// Cached until the next save, undo or redo, so typing in the check-in never walks the store.
    func allSuggestions() -> [TaskSuggestion] {
        if let suggestionCache { return suggestionCache }
        let activities = (try? context.fetch(FetchDescriptor<Activity>())) ?? []
        var byLabel: [String: TaskSuggestion] = [:]
        for a in activities {
            guard let project = a.project, !project.isArchived else { continue }
            let last = a.entries.map(\.start).max() ?? project.createdAt
            let s = TaskSuggestion(project: project.name, activity: a.name, colorHex: project.colorHex,
                                   lastUsed: last, uses: a.entries.count)
            if let existing = byLabel[s.label], existing.lastUsed > s.lastUsed { continue }
            byLabel[s.label] = s
        }
        let all = Array(byLabel.values)
        suggestionCache = all
        return all
    }

    func suggestions(matching query: String, limit: Int = 6) -> [TaskSuggestion] {
        Array(Ranking.rank(allSuggestions(), query: query).prefix(limit))
    }

    func projectColorHex(named name: String) -> String? {
        if colorCache == nil {
            let projects = (try? context.fetch(FetchDescriptor<Project>())) ?? []
            colorCache = Dictionary(projects.map { ($0.name.lowercased(), $0.colorHex) }, uniquingKeysWith: { a, _ in a })
        }
        return colorCache?[name.trimmingCharacters(in: .whitespaces).lowercased()]
    }

    /// Reported time on `day` (rounded per Settings), including the running block.
    func total(on day: Date) -> TimeInterval {
        Totals.sum(entries(in: Format.dayInterval(day)), now: now, step: settings.roundingStep)
    }

    /// The end of the latest completed block that ends at or before `date`.
    func latestCompletedEnd(before date: Date) -> Date? {
        var descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.end != nil },
                                                sortBy: [SortDescriptor(\.start, order: .reverse)])
        descriptor.fetchLimit = 20
        return ((try? context.fetch(descriptor)) ?? []).compactMap(\.end).filter { $0 <= date }.max()
    }

    /// When the last finished block of `day` ends.
    func latestEnd(on day: Date) -> Date? {
        entries(in: Format.dayInterval(day)).compactMap(\.end).max()
    }

    func entries(in interval: DateInterval) -> [Entry] {
        let descriptor = FetchDescriptor<Entry>(predicate: Entry.starting(in: interval), sortBy: [SortDescriptor(\.start)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Blocks whose `Project: task` or note contains `query`, newest first. Archived projects
    /// are included: search covers everything ever tracked.
    func search(_ query: String, limit: Int = 300) -> [Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let activities = (try? context.fetch(FetchDescriptor<Activity>())) ?? []
        var found = activities.filter { $0.label.asDisplayLabel.localizedStandardContains(q) || $0.label.localizedStandardContains(q) }
            .flatMap(\.entries)
        let noted = (try? context.fetch(FetchDescriptor<Entry>(predicate: #Predicate { $0.note != nil }))) ?? []
        found += noted.filter { $0.note?.localizedStandardContains(q) ?? false }
        var seen = Set<PersistentIdentifier>()
        return Array(found.filter { seen.insert($0.persistentModelID).inserted }
            .sorted { $0.start > $1.start }
            .prefix(limit))
    }

    // MARK: - Ticking

    private func startTicker() {
        ticker?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    func tick() {
        let t = clock()
        // Refresh every second while a timer is visible, else once a minute.
        if isTracking || !Calendar.current.isDate(now, equalTo: t, toGranularity: .minute) { now = t }
        if t.timeIntervalSince(lastHeartbeat) >= 30 { writeHeartbeat(t) }
        guard t.timeIntervalSince(lastSlowTick) >= 5 else { return }
        lastSlowTick = t
        checkIdle()
        checkAsk(at: t)
    }

    func checkAsk(at t: Date) {
        guard let next = nextAskAt, t >= next else { return }
        if canAsk {
            nextAskAt = t.addingTimeInterval(TimeInterval(max(1, settings.askIntervalMinutes) * 60))
            onAskDue?()
        } else {
            nextAskAt = t.addingTimeInterval(60)
        }
    }

    func writeHeartbeat(_ t: Date? = nil) {
        let t = t ?? clock()
        lastHeartbeat = t
        defaults.set(t, forKey: Self.heartbeatKey)
    }

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()
        let awayNames: [(NotificationCenter, Notification.Name)] = [
            (ws, NSWorkspace.willSleepNotification), (ws, NSWorkspace.screensDidSleepNotification),
            (dist, Notification.Name("com.apple.screenIsLocked")),
        ]
        let backNames: [(NotificationCenter, Notification.Name)] = [
            (ws, NSWorkspace.screensDidWakeNotification), (dist, Notification.Name("com.apple.screenIsUnlocked")),
        ]
        for (center, name) in awayNames {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.noteAway()
                    self?.writeHeartbeat()
                }
            }
            observers.append((center, token))
        }
        for (center, name) in backNames {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.noteBack() }
            }
            observers.append((center, token))
        }
    }

    // MARK: - Private

    private func open(_ activity: Activity, at date: Date, note: String? = nil) {
        let entry = Entry(start: date, end: nil, activity: activity, note: note)
        context.insert(entry)
        runningEntry = entry
        lastActivityLabel = activity.label
        isPaused = false
    }

    private func close(at date: Date) {
        guard let entry = runningEntry else { return }
        if date.timeIntervalSince(entry.start) < 1 {
            context.delete(entry) // nothing to keep
        } else {
            entry.end = date
        }
        lastActivityLabel = entry.activity?.label ?? lastActivityLabel
        runningEntry = nil
        now = date
    }

    private func recoverOnLaunch() {
        let t = clock()
        let descriptor = FetchDescriptor<Entry>(predicate: #Predicate { $0.end == nil },
                                                sortBy: [SortDescriptor(\.start, order: .reverse)])
        let running = (try? context.fetch(descriptor)) ?? []
        defer { save() }
        // More than one open block can only come from a crash; close the older ones.
        for (older, newer) in zip(running.dropFirst(), running) { older.end = max(older.start, newer.start) }

        if let entry = running.first {
            lastActivityLabel = entry.activity?.label
            let beat = defaults.object(forKey: Self.heartbeatKey) as? Date ?? entry.start
            if t.timeIntervalSince(beat) > 180 {
                // The app was not running (quit, crash, reboot): end the block when we last saw it.
                let end = max(entry.start, beat)
                if end.timeIntervalSince(entry.start) < 60 { context.delete(entry) } else { entry.end = end }
                let away = t.timeIntervalSince(end)
                if away < Self.longAway, Calendar.current.isDate(end, inSameDayAs: t), settings.isWorkTime(t) {
                    pendingAway = DateInterval(start: end, end: t)
                    pendingResumeLabel = lastActivityLabel
                }
            } else {
                runningEntry = entry
            }
        } else {
            lastActivityLabel = latestEntry()?.activity?.label
        }
    }

    private func latestEntry() -> Entry? {
        var recent = FetchDescriptor<Entry>(sortBy: [SortDescriptor(\.start, order: .reverse)])
        recent.fetchLimit = 1
        return (try? context.fetch(recent))?.first
    }

    private func findActivity(_ label: String) -> Activity? {
        let (p, a) = EntryParser.splitLabel(label)
        let projects = (try? context.fetch(FetchDescriptor<Project>())) ?? []
        return projects.first { $0.name.localizedCaseInsensitiveCompare(p) == .orderedSame }?
            .activities.first { $0.name.localizedCaseInsensitiveCompare(a) == .orderedSame }
    }

    private func nextWorkStart(after date: Date) -> Date {
        let cal = Calendar.current
        for offset in 1...8 {
            guard let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: date)) else { continue }
            if !settings.workHoursOnly || settings.workDays.contains(cal.component(.weekday, from: day)) {
                return cal.date(byAdding: .minute, value: settings.workStartMinutes, to: day) ?? day
            }
        }
        return cal.date(byAdding: .day, value: 1, to: date) ?? date
    }

    private func findOrCreateProject(named name: String) -> Project {
        let all = (try? context.fetch(FetchDescriptor<Project>())) ?? []
        if let existing = all.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            if existing.isArchived { existing.isArchived = false } // using it again brings it back
            return existing
        }
        let used = Set(all.map(\.colorHex))
        let color = Theme.palette.first { !used.contains($0) } ?? Theme.palette[all.count % Theme.palette.count]
        let project = Project(name: name, colorHex: color, order: (all.map(\.order).max() ?? -1) + 1)
        context.insert(project)
        return project
    }

    private func findOrCreateActivity(named name: String, in project: Project) -> Activity {
        if let existing = project.activities.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        let activity = Activity(name: name, project: project)
        context.insert(activity)
        project.activities.append(activity)
        return activity
    }

    static func cleaned(_ note: String?) -> String? {
        guard let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else { return nil }
        return note
    }

    /// Runs a real-time tracking change and saves it. It is not part of the undo history.
    private func untracked(_ body: () -> Void) {
        body()
        save()
    }

    private func save() {
        suggestionCache = nil
        colorCache = nil
        do {
            try context.save()
            saveError = nil
        } catch {
            saveError = error.localizedDescription
            Self.log.error("Save failed: \(error.localizedDescription, privacy: .public)")
        }
        revision += 1
    }

    private static let log = Logger(subsystem: "com.timelet.app", category: "store")
}
