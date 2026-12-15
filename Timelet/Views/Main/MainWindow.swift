import SwiftUI
import SwiftData

/// Main window (2a): NavigationSplitView with the vibrancy sidebar and the selected detail.
struct MainWindow: View {
    @Environment(TrackingEngine.self) private var engine
    @Environment(UICoordinator.self) private var ui
    @Environment(CheckInController.self) private var checkIn
    @Environment(Pomodoro.self) private var pomodoro
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow
    @State private var pickingDate = false
    @State private var editingProject: Project?
    @Query private var projects: [Project]

    var body: some View {
        @Bindable var ui = ui
        NavigationSplitView {
            Sidebar(selection: $ui.selection, today: engine.now)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            detail
                .navigationTitle(isSearching ? String(localized: "Search") : navTitle)
                .navigationSubtitle(isSearching ? "" : navSubtitle)
                .toolbar { toolbar }
        }
        .searchable(text: $ui.searchText, placement: .toolbar, prompt: "Tasks and notes")
        .modifier(SearchFocus(request: ui.searchRequest))
        .navigationSplitViewStyle(.balanced)
        .overlay(alignment: .top) { SaveErrorBanner() }
        .sheet(item: $ui.addEntry) { AddEntryView(request: $0) }
        .sheet(item: $editingProject) { ProjectEditorView(project: $0) }
        .onAppear { ui.openMainWindow = { openWindow(id: "main") } }
        .onChange(of: ui.pickDateRequest) { pickingDate = true }
    }

    private var isSearching: Bool { !ui.searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    @ViewBuilder
    private var detail: some View {
        if isSearching {
            SearchResultsView(query: ui.searchText)
        } else {
            selectedDetail
        }
    }

    @ViewBuilder
    private var selectedDetail: some View {
        switch ui.selection {
        case .today: DayView(date: ui.selectedDate)
        case .week: WeekView(weekDate: ui.selectedDate)
        case .statistics: StatisticsView(period: ui.statsPeriod, date: ui.selectedDate)
        case .project:
            if let project = selectedProject { ProjectDetailView(project: project) } else { DayView(date: ui.selectedDate) }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        @Bindable var ui = ui
        if let project = selectedProject {
            ToolbarItem(placement: .navigation) {
                Button { editingProject = project } label: { Label("Edit project", systemImage: "pencil") }
                    .help("Rename or recolor \(project.name)")
            }
        } else {
            ToolbarItemGroup(placement: .navigation) {
                Button { ui.shiftDay(-1) } label: { Image(systemName: "chevron.backward") }
                    .help(ui.previousHelp)
                Button { ui.shiftDay(1) } label: { Image(systemName: "chevron.forward") }
                    .help(ui.nextHelp)
                    .disabled(isCurrentPeriod)
                Button { pickingDate.toggle() } label: { Image(systemName: "calendar") }
                    .help("Go to date… (⇧⌘T)")
                    .popover(isPresented: $pickingDate, arrowEdge: .bottom) { datePicker }
                if !isCurrentPeriod {
                    Button(currentPeriodTitle) { ui.selectedDate = .now }
                        .help("⌘T")
                }
            }
            if ui.selection == .statistics {
                ToolbarItem(placement: .navigation) {
                    Picker("Period", selection: $ui.statsPeriod) {
                        ForEach(StatsPeriod.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            TrackingPill()
            Button { pomodoro.isActive ? pomodoro.stop() : pomodoro.start() } label: {
                Label(pomodoro.isActive ? "Stop focus" : "Focus", systemImage: pomodoro.isActive ? "target" : "scope")
            }
            .help(pomodoro.isActive ? "Stop the focus session (⌥⌘F)" : "Start a \(settings.pomodoroFocusMinutes)-minute focus session (⌥⌘F)")
            .disabled(!pomodoro.isActive && engine.runningEntry == nil && engine.lastActivityLabel == nil)
            Button { checkIn.present() } label: { Label("Check in", systemImage: "timer") }
                .help("Check in — switch or start a task (⌘K)")
            Button { ui.requestAddEntry() } label: { Label("Add time", systemImage: "plus") }
                .help("Add time manually (⌘N)")
        }
    }

    private var datePicker: some View {
        DatePicker("Go to date", selection: Binding(
            get: { ui.selectedDate },
            set: { ui.selectedDate = $0; pickingDate = false }
        ), in: ...engine.now, displayedComponents: .date)
        .datePickerStyle(.graphical)
        .labelsHidden()
        .padding(12)
    }

    private var currentPeriodTitle: String {
        switch ui.pagingUnit {
        case .weekOfYear: String(localized: "This Week")
        case .month: String(localized: "This Month")
        default: String(localized: "Today")
        }
    }

    // MARK: Titles

    private var selectedProject: Project? {
        guard case .project(let id) = ui.selection else { return nil }
        return projects.first { $0.persistentModelID == id }
    }

    private var navTitle: String {
        switch ui.selection {
        case .today: Format.dayTitle(ui.selectedDate, now: engine.now)
        case .week: Format.weekTitle(ui.selectedDate, now: engine.now)
        case .statistics: String(localized: "Statistics")
        case .project: selectedProject?.name ?? ""
        }
    }

    private var navSubtitle: String {
        switch ui.selection {
        case .today: Format.longDate(ui.selectedDate)
        case .week: Format.weekSubtitle(ui.selectedDate)
        case .statistics: ui.statsPeriod.title(ui.selectedDate, now: engine.now)
        case .project: String(localized: "Project")
        }
    }

    private var isCurrentPeriod: Bool {
        Calendar.current.isDate(ui.selectedDate, equalTo: engine.now, toGranularity: ui.pagingUnit)
    }
}

/// Shown while changes cannot be written to disk.
private struct SaveErrorBanner: View {
    @Environment(TrackingEngine.self) private var engine

    var body: some View {
        if let error = engine.saveError {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text("Changes can't be saved: \(error)")
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button("Show Backups") {
                    NSWorkspace.shared.activateFileViewerSelecting([Backups.directory(for: AppModel.storeURL())])
                }
            }
            .font(.system(size: 12.5))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.red.opacity(0.9), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(12)
        }
    }
}

/// Focuses the toolbar search field when Find (⌘F) is chosen. `searchFocused` needs macOS 15;
/// on 14 the field is still a click away.
private struct SearchFocus: ViewModifier {
    let request: Int
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
                .searchFocused($focused)
                .onChange(of: request) { focused = true }
        } else {
            content
        }
    }
}
