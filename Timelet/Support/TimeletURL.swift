import Foundation

/// `timelet://` links, for launchers, scripts and other apps (`timelet-debug://` in Debug builds):
///
///     timelet://track?task=Client-X:%20Review%20since%2014:00
///     timelet://pause · timelet://resume · timelet://stop · timelet://checkin
///     timelet://add?task=Admin:%20Email&when=9-9:30
///     timelet://open        (the Today view)
enum TimeletURL {
    enum Action: Equatable {
        case track(String)
        case pause, resume, stop, checkIn, open
        case add(task: String, when: String)
    }

    static func parse(_ url: URL) -> Action? {
        guard let scheme = url.scheme?.lowercased(), scheme.hasPrefix("timelet") else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        switch (url.host ?? "").lowercased() {
        case "track", "start": return value("task").map(Action.track)
        case "pause": return .pause
        case "resume": return .resume
        case "stop": return .stop
        case "checkin", "check-in": return .checkIn
        case "open", "": return .open
        case "add":
            guard let task = value("task"), let when = value("when") else { return nil }
            return .add(task: task, when: when)
        default: return nil
        }
    }

    @MainActor
    static func handle(_ url: URL, app: AppModel) {
        guard let action = parse(url) else { return }
        let engine = app.engine
        switch action {
        case .track(let task): engine.track(task)
        case .pause: engine.pause()
        case .resume: if engine.isPaused { engine.resume() } else if engine.runningEntry == nil { engine.continuePrevious() }
        case .stop: engine.stopTracking()
        case .checkIn: app.checkIn.present()
        case .open: app.ui.show(.today)
        case .add(let task, let when):
            guard let interval = AddEntryInterval.parse(when, day: engine.now, now: engine.now,
                                                        endToday: engine.runningEntry?.start ?? engine.now,
                                                        startOn: { engine.latestEnd(on: $0) ?? $0.addingTimeInterval(9 * 3600) })
            else { return }
            engine.addEntry(text: task, start: interval.start, end: interval.end, note: nil)
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
