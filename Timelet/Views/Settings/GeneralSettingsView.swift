import SwiftUI

/// General tab (2d): tracking, check-ins, appearance and data, in grouped inset cards.
struct GeneralSettingsView: View {
    var body: some View {
        ScrollView { GeneralSettingsContent() }
            .background(Theme.contentBackground)
    }
}

/// The card content of the General tab, extracted so it can render outside a ScrollView.
struct GeneralSettingsContent: View {
    @Environment(TrackingEngine.self) private var engine
    @Environment(AppSettings.self) private var settingsEnv
    @Environment(ContextSuggester.self) private var suggester
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var canReadTitles = WorkContext.canReadWindowTitles

    private static let weekdays = Calendar.current.veryShortStandaloneWeekdaySymbols

    var body: some View {
        @Bindable var settings = settingsEnv
        VStack(alignment: .leading, spacing: 6) {
            SettingsSectionLabel(text: "CHECK-INS")
            SettingsCard {
                SettingsRow(label: "Ask every") {
                    Picker("", selection: $settings.askIntervalMinutes) {
                        ForEach(AppSettings.intervalOptions, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                Hairline()
                SettingsRow(label: "Style") {
                    Picker("", selection: $settings.checkInStyle) {
                        ForEach(CheckInStyle.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                SettingsFootnote(verbatim: settings.checkInStyle.help)
                Hairline()
                SettingsRow(label: "Split time when I switch tasks") {
                    Toggle("", isOn: $settings.splitsTimeAtCheckIn)
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                }
                Hairline()
                SettingsRow(label: "Only during work hours") {
                    Toggle("", isOn: $settings.workHoursOnly)
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                }
                if settings.workHoursOnly {
                    Hairline()
                    SettingsRow(label: "Hours") {
                        HStack(spacing: 6) {
                            DatePicker("", selection: timeBinding(\.workStartMinutes), displayedComponents: .hourAndMinute)
                                .labelsHidden()
                            Text("–").foregroundStyle(Theme.textTertiary)
                            DatePicker("", selection: timeBinding(\.workEndMinutes), displayedComponents: .hourAndMinute)
                                .labelsHidden()
                        }
                    }
                    Hairline()
                    SettingsRow(label: "Days") {
                        HStack(spacing: 3) {
                            ForEach(orderedWeekdays, id: \.self) { day in
                                let on = settings.workDays.contains(day)
                                Button(Self.weekdays[day - 1]) {
                                    if on { settings.workDays.remove(day) } else { settings.workDays.insert(day) }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 22, height: 22)
                                .foregroundStyle(on ? .white : Theme.textSecondary)
                                .background(Circle().fill(on ? Theme.accent : Theme.fieldTint))
                            }
                        }
                    }
                }
            }

            SettingsSectionLabel(text: "SUGGESTIONS").padding(.top, 8)
            SettingsCard {
                SettingsRow(label: "Learn from the app in front") {
                    Toggle("", isOn: $settings.contextFromApps)
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                }
                if settings.contextFromApps {
                    Hairline()
                    SettingsRow(label: "Also from window titles") {
                        Toggle("", isOn: Binding(
                            get: { settings.contextFromWindowTitles },
                            set: { on in
                                settings.contextFromWindowTitles = on
                                if on && !WorkContext.canReadWindowTitles { WorkContext.requestWindowTitleAccess() }
                            }))
                            .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                    }
                    if settings.contextFromWindowTitles && !canReadTitles {
                        SettingsFootnote(text: "Allow Timelet in System Settings › Privacy & Security › Accessibility.")
                    }
                }
                Hairline()
                SettingsRow(label: "Suggest calendar events") {
                    Toggle("", isOn: Binding(
                        get: { settings.calendarSuggestions && suggester.calendarAuthorized },
                        set: { on in
                            settings.calendarSuggestions = on
                            if on && !suggester.calendarAuthorized {
                                Task { settings.calendarSuggestions = await suggester.requestCalendarAccess() }
                            }
                        }))
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                }
                SettingsFootnote(text: "Timelet learns from your check-in answers. Nothing leaves this Mac.")
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                canReadTitles = WorkContext.canReadWindowTitles
            }

            SettingsSectionLabel(text: "TRACKING").padding(.top, 8)
            SettingsCard {
                SettingsRow(label: "Notice when I'm away") {
                    Toggle("", isOn: $settings.idleDetectionEnabled)
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                }
                if settings.idleDetectionEnabled {
                    Hairline()
                    SettingsRow(label: "After") {
                        Picker("", selection: $settings.idleThresholdMinutes) {
                            ForEach(AppSettings.idleOptions, id: \.self) { Text("\($0) minutes idle").tag($0) }
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                    }
                    SettingsFootnote(text: "Idle time, sleep and a locked screen are taken out of the running task. When you're back, Timelet asks what you were doing.")
                }
                Hairline()
                SettingsRow(label: "Round durations to") {
                    Picker("", selection: $settings.roundToMinutes) {
                        ForEach(AppSettings.roundingOptions, id: \.self) { opt in
                            Text(opt == 0 ? "Exact" : "\(opt) minutes").tag(opt)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                SettingsFootnote(text: "Affects totals and exports only; recorded times are kept exact.")
            }

            SettingsSectionLabel(text: "FOCUS AND BREAKS").padding(.top, 8)
            SettingsCard {
                minutesRow("Focus session", $settings.pomodoroFocusMinutes, AppSettings.focusOptions)
                Hairline()
                minutesRow("Break", $settings.pomodoroShortBreakMinutes, AppSettings.shortBreakOptions)
                Hairline()
                minutesRow("Long break", $settings.pomodoroLongBreakMinutes, AppSettings.longBreakOptions)
                Hairline()
                SettingsRow(label: "Long break after") {
                    Picker("", selection: $settings.pomodoroLongBreakEvery) {
                        ForEach(AppSettings.longBreakEveryOptions, id: \.self) { Text("\($0) sessions").tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                SettingsFootnote(text: "Breaks pause tracking and the task resumes when they end. Check-ins wait while you focus.")
                Hairline()
                SettingsRow(label: "Suggest a break after") {
                    Picker("", selection: $settings.breakReminderMinutes) {
                        ForEach(AppSettings.breakReminderOptions, id: \.self) { m in
                            Text(m == 0 ? "Never" : m == 60 ? "1 hour" : m % 60 == 0 ? "\(m / 60) hours" : "\(m) minutes").tag(m)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                SettingsFootnote(text: "Counts work across task switches; stopping or being away for 5 minutes resets it.")
                Hairline()
                SettingsRow(label: "Play sounds") {
                    Toggle("", isOn: $settings.playsSounds)
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                }
            }

            SettingsSectionLabel(text: "APPEARANCE").padding(.top, 8)
            SettingsCard {
                SettingsRow(label: "Appearance") {
                    Picker("", selection: $settings.appearance) {
                        ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                Hairline()
                SettingsRow(label: "Menu bar shows") {
                    Picker("", selection: $settings.menuBarDisplay) {
                        ForEach(MenuBarDisplay.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                Hairline()
                SettingsRow(label: "Show in Dock") {
                    Toggle("", isOn: $settings.showDockIcon)
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                }
                Hairline()
                SettingsRow(label: "Launch at login") {
                    Toggle("", isOn: $launchAtLogin)
                        .labelsHidden().toggleStyle(.switch).tint(Theme.toggleOn)
                        .onChange(of: launchAtLogin) { LoginItem.set(launchAtLogin) }
                }
            }

            SettingsSectionLabel(text: "DATA").padding(.top, 8)
            SettingsCard {
                SettingsRow(label: "Export to CSV") {
                    Button("Export…") { Exporter.exportInteractively(engine: engine) }
                }
                Hairline()
                SettingsRow(label: "Data folder") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([AppModel.storeURL()])
                    }
                }
                Hairline()
                SettingsRow(label: "Daily backups") {
                    Button("Restore…") { restoreBackup() }
                        .disabled(latestBackup == nil)
                }
                SettingsFootnote(verbatim: backupFootnote)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
    }

    private var latestBackup: URL? { Backups.list(for: AppModel.storeURL()).first }

    private var backupFootnote: String {
        guard let latest = latestBackup, let day = Backups.date(of: latest) else {
            return String(localized: "The first backup is made today.")
        }
        return String(localized: "Latest: \(Format.monthDay(day)). The last \(Backups.keep) days are kept.")
    }

    /// Picks a backup, confirms, and restores it at relaunch (the store must be closed).
    private func restoreBackup() {
        let store = AppModel.storeURL()
        let panel = NSOpenPanel()
        panel.directoryURL = Backups.directory(for: store)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Restore")
        guard panel.runModal() == .OK, let backup = panel.url else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Replace your data with \(backup.deletingPathExtension().lastPathComponent)?")
        alert.informativeText = String(localized: "Timelet restarts. Your current data is kept in the Backups folder.")
        alert.addButton(withTitle: String(localized: "Restore and Restart"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Backups.scheduleRestore(backup)
        Backups.relaunch()
    }

    /// Weekdays in the user's calendar order (Monday first in most of Europe).
    private var orderedWeekdays: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }

    /// Binds a minutes-from-midnight setting to a `Date` for the time pickers.
    private func minutesRow(_ label: LocalizedStringKey, _ value: Binding<Int>, _ options: [Int]) -> some View {
        SettingsRow(label: label) {
            Picker("", selection: value) {
                ForEach(options, id: \.self) { Text("\($0) minutes").tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }

    private func timeBinding(_ keyPath: ReferenceWritableKeyPath<AppSettings, Int>) -> Binding<Date> {
        Binding(
            get: { settingsEnv[keyPath: keyPath].asTimeOfDayToday },
            set: { newDate in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                settingsEnv[keyPath: keyPath] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }
        )
    }
}

/// Explanatory text under a settings row.
struct SettingsFootnote: View {
    private let content: Text

    init(text: LocalizedStringKey) { content = Text(text) }
    init(verbatim: String) { content = Text(verbatim) }

    var body: some View {
        content
            .font(.system(size: 11))
            .foregroundStyle(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.bottom, 9)
            .padding(.top, -3)
    }
}
