import AppKit
import ApplicationServices

/// Where the person is when they answer a check-in: the app in front, its window title (when
/// allowed in Settings, through Accessibility) and the meeting under way. Nothing leaves the Mac.
struct WorkContext: Equatable {
    var appName: String?
    var bundleID: String?
    var windowTitle: String?
    var eventTitle: String?

    /// What the memory learns from: the app, the words of the window title (repository, file,
    /// ticket, page) and the meeting.
    var keys: [String] {
        var out: [String] = []
        if let bundleID { out.append("app:\(bundleID)") }
        out += Self.words(windowTitle ?? "").map { "word:\($0)" }
        if let eventTitle, !eventTitle.isEmpty { out.append("event:\(eventTitle.lowercased())") }
        return out
    }

    var words: [String] { Self.words(windowTitle ?? "") }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "from", "untitled", "edited", "window", "new", "tab", "tabs", "home",
        "google", "chrome", "safari", "firefox", "arc", "code", "visual", "studio", "xcode", "terminal",
    ]

    /// Distinct lowercased words of three characters or more; `-` and `_` stay inside words so
    /// ticket keys (`PROJ-123`) and branch names survive.
    static func words(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
            .map(String.init)
            .filter { $0.count >= 3 && !stopWords.contains($0) && seen.insert($0).inserted }
            .prefix(24)
            .map { $0 }
    }

    /// The context of `app` (the app that was in front before Timelet showed itself).
    @MainActor
    static func capture(_ app: NSRunningApplication?, windowTitles: Bool) -> WorkContext {
        guard let app, app != NSRunningApplication.current else { return WorkContext() }
        return WorkContext(appName: app.localizedName, bundleID: app.bundleIdentifier,
                           windowTitle: windowTitles ? focusedWindowTitle(of: app.processIdentifier) : nil)
    }

    /// Whether Timelet may read window titles (System Settings › Privacy › Accessibility).
    static var canReadWindowTitles: Bool { AXIsProcessTrusted() }

    /// Asks macOS to list Timelet under Accessibility, prompting the person once.
    static func requestWindowTitleAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private static func focusedWindowTitle(of pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25) // a hung app must not freeze the check-in
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success else { return nil }
        return title as? String
    }
}
