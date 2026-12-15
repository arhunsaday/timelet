import SwiftUI
import SwiftData
import SQLite3

/// Asks for "add an entry" (optionally prefilled, e.g. from a gap in the day timeline).
struct AddEntryRequest: Identifiable, Equatable {
    let id = UUID()
    var day: Date
    var start: Date?
    var end: Date?
    var text: String = ""
    /// Tasks to offer first, e.g. the blocks either side of a gap.
    var suggested: [String] = []
}

/// Routes menu-command actions that need to reach a specific window/sheet.
@MainActor
@Observable
final class UICoordinator {
    var selection: SidebarItem = .today
    var selectedDate: Date = .now
    var statsPeriod: StatsPeriod = .week
    /// Bumped by the Go to Date command; the main window opens its date picker.
    var pickDateRequest = 0
    var searchText = ""
    /// Bumped by the Find command; the main window focuses its search field.
    var searchRequest = 0
    var addEntry: AddEntryRequest?
    /// The day whose end-of-day review is showing.
    var reviewDate: Date?
    @ObservationIgnored var openMainWindow: (() -> Void)?

    func requestAddEntry(start: Date? = nil, end: Date? = nil, text: String = "", suggested: [String] = []) {
        openDashboard()
        addEntry = AddEntryRequest(day: start ?? selectedDate, start: start, end: end, text: text, suggested: suggested)
    }

    /// Opens the day with its review on top.
    func review(day: Date) {
        selection = .today
        selectedDate = day
        reviewDate = day
        openDashboard()
    }

    func openDashboard() {
        openMainWindow?()
        NSApp.activate()
    }

    func show(_ item: SidebarItem) {
        selection = item
        openDashboard()
    }

    /// The step ⌘[ / ⌘] move by in the current view.
    var pagingUnit: Calendar.Component {
        switch selection {
        case .today, .project: .day
        case .week: .weekOfYear
        case .statistics: statsPeriod.component
        }
    }

    /// `Previous Day`, `Previous Week` or `Previous Month`, for the menu.
    var previousTitle: String {
        switch pagingUnit {
        case .weekOfYear: String(localized: "Previous Week")
        case .month: String(localized: "Previous Month")
        default: String(localized: "Previous Day")
        }
    }

    /// `Next Day`, `Next Week` or `Next Month`, for the menu.
    var nextTitle: String {
        switch pagingUnit {
        case .weekOfYear: String(localized: "Next Week")
        case .month: String(localized: "Next Month")
        default: String(localized: "Next Day")
        }
    }

    /// `Previous day (⌘[)`, `Previous week (⌘[)` or `Previous month (⌘[)`, for the toolbar tooltip.
    var previousHelp: String {
        switch pagingUnit {
        case .weekOfYear: String(localized: "Previous week (⌘[)")
        case .month: String(localized: "Previous month (⌘[)")
        default: String(localized: "Previous day (⌘[)")
        }
    }

    /// `Next day (⌘])`, `Next week (⌘])` or `Next month (⌘])`, for the toolbar tooltip.
    var nextHelp: String {
        switch pagingUnit {
        case .weekOfYear: String(localized: "Next week (⌘])")
        case .month: String(localized: "Next month (⌘])")
        default: String(localized: "Next day (⌘])")
        }
    }

    func shiftDay(_ steps: Int) {
        if case .project = selection { selection = .today }
        selectedDate = Calendar.current.date(byAdding: pagingUnit, value: steps, to: selectedDate) ?? selectedDate
    }
}

/// Owns the app-wide singletons: the SwiftData container, settings, tracking engine,
/// check-in controller, and global shortcuts.
@MainActor
@Observable
final class AppModel {
    let container: ModelContainer
    let settings: AppSettings
    let engine: TrackingEngine
    let pomodoro: Pomodoro
    let breakReminder: BreakReminder
    let checkIn: CheckInController
    let ui: UICoordinator
    let suggester: ContextSuggester
    @ObservationIgnored private var backupTimer: Timer?

    init() {
        let settings = AppSettings()
        let env = ProcessInfo.processInfo.environment
        let container = Self.openContainer(inMemory: env["TIMELET_IN_MEMORY"] == "1")

        // Demo data only on request (screenshots, trying the app) — never mixed into real use.
        if env["TIMELET_SAMPLE"] == "1",
           ((try? container.mainContext.fetch(FetchDescriptor<Project>()))?.isEmpty) ?? true {
            SampleData.seed(into: container.mainContext)
        }

        let engine = TrackingEngine(context: container.mainContext, settings: settings)
        let inMemory = env["TIMELET_IN_MEMORY"] == "1" || env["TIMELET_SAMPLE"] == "1"
        let suggester = ContextSuggester(
            memory: ContextMemory(url: inMemory ? nil : Self.dataDirectory().appendingPathComponent("context.json")),
            settings: settings)
        let checkIn = CheckInController()
        checkIn.configure(engine: engine, settings: settings, suggester: suggester)
        engine.onAskDue = { [weak checkIn] in checkIn?.ask() }
        engine.onAwayReturn = { [weak checkIn] away in checkIn?.presentAway(seconds: away) }
        let pomodoro = Pomodoro(engine: engine, settings: settings)
        engine.asksSuppressed = { [weak pomodoro] in pomodoro?.isFocusing ?? false }
        pomodoro.onEvent = { [weak checkIn, weak pomodoro] event in
            if let pomodoro { checkIn?.announce(event, pomodoro: pomodoro) }
        }
        checkIn.pomodoro = pomodoro
        let breakReminder = BreakReminder(engine: engine, pomodoro: pomodoro, settings: settings)
        breakReminder.onEvent = { [weak checkIn, weak breakReminder] event in
            if let breakReminder { checkIn?.announce(event, reminder: breakReminder) }
        }

        self.settings = settings
        self.container = container
        self.engine = engine
        self.pomodoro = pomodoro
        self.breakReminder = breakReminder
        self.checkIn = checkIn
        self.suggester = suggester
        self.ui = UICoordinator()

        registerHotkeys()
        settings.onHotkeysChanged = { [weak self] in self?.registerHotkeys() }
        settings.onIntervalChanged = { [weak engine] in engine?.rescheduleAskTimer() }
        engine.onDoneForToday = { [weak ui = self.ui, weak engine] in
            if let ui, let engine { ui.review(day: engine.now) }
        }

        // Away period found at launch (app was quit or crashed mid-task).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak engine] in engine?.presentPendingAwayIfNeeded() }

        if env["TIMELET_IN_MEMORY"] != "1" { startBackups() }
    }

    /// Today's backup at launch, then a check every hour for Macs that stay up for days.
    private func startBackups() {
        let store = Self.storeURL()
        let backUp = {
            Task.detached(priority: .background) { try? Backups.backUpIfNeeded(store: store) }
        }
        backUp()
        backupTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in backUp() }
    }

    /// Opens the store, upgrading it through `TimeletMigrationPlan`. If it cannot be opened, the
    /// person chooses: restore the latest backup (the broken store is kept aside), look at the
    /// data folder, or quit. Timelet never starts on an empty store in place of their data.
    private static func openContainer(inMemory: Bool) -> ModelContainer {
        let schema = Schema(versionedSchema: TimeletSchemaV1.self)
        let store = storeURL()
        if !inMemory { Backups.performPendingRestore(store: store) }
        while true {
            do {
                let config = inMemory
                    ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                    : ModelConfiguration(schema: schema, url: store)
                return try ModelContainer(for: schema, migrationPlan: TimeletMigrationPlan.self, configurations: [config])
            } catch {
                let latest = Backups.list(for: store).first
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = String(localized: "Timelet can't open its data")
                alert.informativeText = error.localizedDescription
                if let latest, let day = Backups.date(of: latest) {
                    alert.addButton(withTitle: String(localized: "Restore Backup of \(Format.monthDay(day))"))
                }
                alert.addButton(withTitle: String(localized: "Show Data Folder"))
                alert.addButton(withTitle: String(localized: "Quit"))
                let offset = latest == nil ? 1 : 0
                switch alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + offset {
                case 0:
                    if let latest { try? Backups.restore(latest, over: store) }
                case 1:
                    NSWorkspace.shared.activateFileViewerSelecting([store])
                    exit(1)
                default:
                    exit(1)
                }
            }
        }
    }

    /// Re-registers the global shortcuts from Settings. Returns the names macOS refused.
    @discardableResult
    func registerHotkeys() -> [String] {
        var failed: [String] = []
        let hk = GlobalHotkeyManager.shared
        if !hk.register("checkIn", combo: settings.checkInHotkey, action: { [weak checkIn] in checkIn?.toggle() }) {
            failed.append(String(localized: "check-in"))
        }
        if !hk.register("pause", combo: settings.pauseHotkey, action: { [weak engine] in engine?.togglePause() }) {
            failed.append(String(localized: "pause"))
        }
        return failed
    }

    /// `~/Library/Application Support/Timelet` (`Timelet Debug` for Debug builds), or `$TIMELET_DATA_DIR`.
    static func dataDirectory() -> URL {
        let fm = FileManager.default
        let dir: URL
        if let custom = ProcessInfo.processInfo.environment["TIMELET_DATA_DIR"] {
            dir = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            #if DEBUG
            let name = "Timelet Debug"
            #else
            let name = "Timelet"
            #endif
            dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// `<data directory>/Timelet.store`.
    /// Early builds used SwiftData's shared `default.store`, which other apps also use; it is
    /// adopted only if it really holds Timelet's tables.
    static func storeURL() -> URL {
        let fm = FileManager.default
        let url = dataDirectory().appendingPathComponent("Timelet.store")
        let legacy = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("default.store")
        if !fm.fileExists(atPath: url.path), fm.fileExists(atPath: legacy.path), isTimeletStore(legacy) {
            for suffix in ["", "-shm", "-wal"] {
                try? fm.copyItem(atPath: legacy.path + suffix, toPath: url.path + suffix)
            }
        }
        return url
    }

    private static func isTimeletStore(_ url: URL) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('ZENTRY','ZACTIVITY','ZPROJECT')"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt, 0) == 3
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            if let settings = Self.model?.settings { NSApp.setActivationPolicy(settings.showDockIcon ? .regular : .accessory) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Self.model?.engine.writeHeartbeat() }
    }

    /// Timelet lives in the menu bar too; closing the window must not quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// `timelet://…` links from Raycast, scripts or Shortcuts (see `TimeletURL`).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            guard let model = Self.model else { return }
            for url in urls { TimeletURL.handle(url, app: model) }
        }
    }
}

@main
struct TimeletApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var app: AppModel

    init() {
        let model = AppModel()
        _app = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("Timelet", id: "main") {
            Root(app: app) {
                MainWindow()
                    .frame(minWidth: 760, minHeight: 500)
                    .task { SnapshotRunner.runIfNeeded(app: app) }
            }
        }
        .defaultSize(width: 940, height: 660)
        .commands { commands }

        MenuBarExtra {
            Root(app: app) { MenuBarPanel() }
        } label: {
            MenuBarLabel().environment(app.engine).environment(app.settings).environment(app.pomodoro)
        }
        .menuBarExtraStyle(.window)

        Settings {
            Root(app: app) { SettingsView() }
        }
    }

    @CommandsBuilder
    private var commands: some Commands {
        CommandGroup(replacing: .undoRedo) {
            // Never disabled: whether a text field has typing to undo is only known on click.
            Button(app.engine.undoTitle) {
                if let textUndo { textUndo.undo() } else { app.engine.undo() }
            }
            .keyboardShortcut("z", modifiers: .command)
            Button(app.engine.redoTitle) {
                if let textRedo { textRedo.redo() } else { app.engine.redo() }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {
            Button("Add Entry…") { app.ui.requestAddEntry() }
                .keyboardShortcut("n", modifiers: .command)
            Divider()
            Button("Export CSV…") { Exporter.exportInteractively(engine: app.engine) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Find…") {
                app.ui.openDashboard()
                app.ui.searchRequest += 1
            }
            .keyboardShortcut("f", modifiers: .command)
        }
        CommandGroup(after: .sidebar) {
            Button("Today") { app.ui.show(.today) }.keyboardShortcut("1", modifiers: .command)
            Button("Week") { app.ui.show(.week) }.keyboardShortcut("2", modifiers: .command)
            Button("Statistics") { app.ui.show(.statistics) }.keyboardShortcut("3", modifiers: .command)
            Divider()
            Button(app.ui.previousTitle) { app.ui.shiftDay(-1) }.keyboardShortcut("[", modifiers: .command)
            Button(app.ui.nextTitle) { app.ui.shiftDay(1) }.keyboardShortcut("]", modifiers: .command)
            Button("Go to Today") { app.ui.selectedDate = .now }.keyboardShortcut("t", modifiers: .command)
            Button("Go to Date…") {
                if case .project = app.ui.selection { app.ui.selection = .today }
                app.ui.openDashboard()
                app.ui.pickDateRequest += 1
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            Divider()
        }
        CommandMenu("Tracking") {
            Button("Check In…") { app.checkIn.present() }
                .keyboardShortcut("k", modifiers: .command)
            Button(app.engine.isPaused ? "Resume" : "Pause") { app.engine.togglePause() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(app.engine.runningEntry == nil && !app.engine.isPaused)
            Button("Stop Tracking") { app.engine.stopTracking() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(app.engine.runningEntry == nil)
            Button("Done for Today") { app.engine.doneForToday() }
            Button("Review Day") { app.ui.review(day: app.ui.selection == .today ? app.ui.selectedDate : app.engine.now) }
            Divider()
            if app.pomodoro.isActive {
                if app.pomodoro.isOnBreak {
                    Button("Skip Break") { app.pomodoro.skipBreak() }
                }
                Button("Stop Focus Session") { app.pomodoro.stop() }
                    .keyboardShortcut("f", modifiers: [.command, .option])
            } else {
                Button("Start Focus Session") { app.pomodoro.start() }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                    .disabled(app.engine.runningEntry == nil && app.engine.lastActivityLabel == nil)
            }
            Divider()
            Menu("Stop Asking") {
                Button("For 30 Minutes") { app.engine.snooze(for: 30 * 60) }
                Button("For 1 Hour") { app.engine.snooze(for: 3600) }
                Button("For 2 Hours") { app.engine.snooze(for: 2 * 3600) }
                Button("Until Tomorrow") { app.engine.snoozeUntilEndOfDay() }
            }
            if app.engine.isSnoozed {
                Button("Resume Asking") { app.engine.resumeAsking() }
            }
        }
    }
}

extension TimeletApp {
    /// While a text field is being edited, ⌘Z undoes typing; otherwise it undoes the last edit to
    /// recorded time.
    @MainActor private var textUndo: UndoManager? {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable,
              let undo = editor.undoManager, undo.canUndo else { return nil }
        return undo
    }

    @MainActor private var textRedo: UndoManager? {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable,
              let undo = editor.undoManager, undo.canRedo else { return nil }
        return undo
    }
}

/// Injects the shared environment objects + container and applies the appearance preference.
private struct Root<Content: View>: View {
    let app: AppModel
    @ViewBuilder var content: Content

    var body: some View {
        content
            .environment(app)
            .environment(app.engine)
            .environment(app.pomodoro)
            .environment(app.settings)
            .environment(app.checkIn)
            .environment(app.ui)
            .environment(app.suggester)
            .modelContainer(app.container)
            .preferredColorScheme(app.settings.appearance.colorScheme)
    }
}
