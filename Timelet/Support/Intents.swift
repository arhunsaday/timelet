import AppIntents

// Shortcuts actions, Siri/Spotlight phrases and the Focus filter. They act on the running app.

@MainActor
private var model: AppModel? { AppDelegate.model }

struct StartTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Task"
    static let description = IntentDescription("Starts tracking a task, written like a check-in: Project: task, optionally “20m ago” or “since 14:00”.")

    @Parameter(title: "Task", requestValueDialog: "What are you working on?")
    var task: String

    static var parameterSummary: some ParameterSummary { Summary("Start \(\.$task)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let engine = model?.engine else { return .result(dialog: "Timelet isn't ready yet.") }
        engine.track(task)
        return .result(dialog: "Tracking \(engine.currentActivity?.label.asDisplayLabel ?? task).")
    }
}

struct PauseTrackingIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume Tracking"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let engine = model?.engine else { return .result(dialog: "Timelet isn't ready yet.") }
        if engine.isPaused || engine.runningEntry == nil {
            engine.continuePrevious()
            let message = engine.currentActivity.map { String(localized: "Resumed \($0.label.asDisplayLabel).") }
                ?? String(localized: "Nothing to resume.")
            return .result(dialog: "\(message)")
        }
        engine.pause()
        return .result(dialog: "Paused.")
    }
}

struct StopTrackingIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Tracking"

    @MainActor
    func perform() async throws -> some IntentResult {
        model?.engine.stopTracking()
        return .result()
    }
}

struct CheckInIntent: AppIntent {
    static let title: LocalizedStringResource = "Check In"
    static let description = IntentDescription("Opens Timelet's check-in to switch or start a task.")

    @MainActor
    func perform() async throws -> some IntentResult {
        model?.checkIn.present()
        return .result()
    }
}

struct CurrentTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Current Task"
    static let description = IntentDescription("The task being tracked and for how long, or nothing when not tracking.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        guard let engine = model?.engine, let label = engine.currentActivity?.label else {
            return .result(value: nil, dialog: "Not tracking right now.")
        }
        let text = "\(label.asDisplayLabel) · \(Format.duration(engine.elapsed))"
        return .result(value: text, dialog: "\(text)")
    }
}

struct TimeletShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckInIntent(), phrases: ["Check in with \(.applicationName)"],
                    shortTitle: "Check In", systemImageName: "timer")
        AppShortcut(intent: PauseTrackingIntent(), phrases: ["Pause \(.applicationName)", "Resume \(.applicationName)"],
                    shortTitle: "Pause or Resume", systemImageName: "pause")
        AppShortcut(intent: StopTrackingIntent(), phrases: ["Stop \(.applicationName)"],
                    shortTitle: "Stop Tracking", systemImageName: "stop")
        AppShortcut(intent: CurrentTaskIntent(), phrases: ["What am I tracking in \(.applicationName)"],
                    shortTitle: "Current Task", systemImageName: "stopwatch")
    }
}

/// Added to a Focus in System Settings › Focus › Focus Filters. While that Focus is on, the
/// scheduled check-ins wait (the timer keeps running). When the Focus ends the system runs the
/// filter again with its defaults, which turns the quiet off.
struct TimeletFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set Timelet Check-ins"
    static let description: IntentDescription? = IntentDescription("Pause Timelet's check-ins while this Focus is on.")

    @Parameter(title: "Pause check-ins", default: false)
    var pauseCheckIns: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: pauseCheckIns ? "Check-ins paused" : "Check-ins as usual")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        model?.engine.quietForFocus = pauseCheckIns
        return .result()
    }
}
