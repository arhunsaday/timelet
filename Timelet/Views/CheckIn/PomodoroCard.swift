import SwiftUI

/// The corner card shown when a focus session or a break ends. Like the reminder card it never
/// takes the keyboard, and ignoring it lets the cycle carry on.
struct PomodoroCard: View {
    let event: Pomodoro.Event
    let pomodoro: Pomodoro
    let engine: TrackingEngine
    let onSwitch: () -> Void
    let onClose: () -> Void

    var body: some View {
        CornerCard(icon: event == .breakEnded ? "target" : "cup.and.saucer.fill", title: title, subtitle: subtitle) {
            switch event {
            case .focusEnded:
                Button("Stop focus") { pomodoro.stop(); onClose() }
                    .buttonStyle(SecondaryButtonStyle())
                Button("Skip break") { pomodoro.skipBreak(); onClose() }
                    .buttonStyle(SecondaryButtonStyle())
            case .breakEnded:
                Button("Stop focus") { pomodoro.stop(); onClose() }
                    .buttonStyle(SecondaryButtonStyle())
                Button("Switch task…", action: onSwitch)
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private var title: String {
        switch event {
        case .focusEnded(let next):
            next == .longBreak
                ? String(localized: "Focus done · \(pomodoro.minutes(for: next))-minute long break")
                : String(localized: "Focus done · \(pomodoro.minutes(for: next))-minute break")
        case .breakEnded:
            engine.currentActivity.map { String(localized: "Back to \($0.label.asDisplayLabel)") } ?? String(localized: "Back to work")
        }
    }

    private var subtitle: String {
        switch event {
        case .focusEnded:
            String(localized: "Session \(pomodoro.completed) finished · tracking is paused")
        case .breakEnded:
            String(localized: "\(pomodoro.minutes(for: .focus)) minutes of focus · tracking resumed")
        }
    }
}
