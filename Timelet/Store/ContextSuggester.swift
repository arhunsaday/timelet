import AppKit
import EventKit
import Observation

/// A calendar event, reduced to what suggestions need.
struct CalendarEvent: Equatable, Identifiable {
    var id: String { "\(title)-\(start.timeIntervalSince1970)" }
    let title: String
    let start: Date
    let end: Date
    var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

/// Puts the likely task first: what the person usually does in the app and window in front, and
/// the meeting under way (Settings › Suggestions). Learns from check-in answers.
@MainActor
@Observable
final class ContextSuggester {
    @ObservationIgnored let memory: ContextMemory
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var cache: (day: Date, fetched: Date, events: [CalendarEvent])?
    @ObservationIgnored private var storeObserver: NSObjectProtocol?
    /// Bumped when calendar access changes, so views asking for events refresh.
    private(set) var calendarRevision = 0

    /// A context score at or above this marks a suggestion as fitting the context.
    static let fitThreshold = 0.6
    /// A meeting counts as now from a few minutes before it starts to a while after it ends.
    static let eventLead: TimeInterval = 5 * 60
    static let eventTrail: TimeInterval = 15 * 60

    init(memory: ContextMemory, settings: AppSettings) {
        self.memory = memory
        self.settings = settings
        storeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cache = nil
                self?.calendarRevision += 1
            }
        }
    }

    // MARK: Context

    func capture(_ app: NSRunningApplication?) -> WorkContext {
        guard settings.contextFromApps else { return WorkContext() }
        return WorkContext.capture(app, windowTitles: settings.contextFromWindowTitles)
    }

    /// `all` with tasks that fit `context` first (marked with a hint), then by recency.
    func order(_ all: [TaskSuggestion], for context: WorkContext) -> [TaskSuggestion] {
        let scores = scores(all, for: context)
        let fitting = all.filter { (scores[$0.label] ?? 0) >= Self.fitThreshold }
            .sorted { (scores[$0.label] ?? 0, $0.lastUsed) > (scores[$1.label] ?? 0, $1.lastUsed) }
            .map { s -> TaskSuggestion in
                var s = s
                s.hint = .context(context.appName ?? "")
                return s
            }
        let fittingLabels = Set(fitting.map(\.label))
        return fitting + Ranking.rank(all.filter { !fittingLabels.contains($0.label) }, query: "")
    }

    /// Learned scores, plus a nudge for a task whose project or name appears in the window title,
    /// so a fresh install already suggests something sensible.
    func scores(_ all: [TaskSuggestion], for context: WorkContext) -> [String: Double] {
        var scores = memory.scores(for: context)
        let words = Set(context.words)
        guard !words.isEmpty else { return scores }
        for s in all {
            let projectWords = WorkContext.words(s.project)
            let activityWords = WorkContext.words(s.activity)
            if !projectWords.isEmpty, projectWords.allSatisfy(words.contains) { scores[s.label, default: 0] += Self.fitThreshold }
            if !activityWords.isEmpty, activityWords.allSatisfy(words.contains) { scores[s.label, default: 0] += 0.4 }
        }
        return scores
    }

    func learn(_ context: WorkContext, label: String) {
        guard !context.keys.isEmpty else { return }
        memory.learn(context, label: label)
    }

    // MARK: Calendar

    var calendarAuthorized: Bool { _ = calendarRevision; return EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestCalendarAccess() async -> Bool {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        cache = nil
        calendarRevision += 1
        return granted
    }

    /// Timed events of `day` the person has not declined, when calendar suggestions are on.
    func events(on day: Date, now: Date) -> [CalendarEvent] {
        guard settings.calendarSuggestions, calendarAuthorized else { return [] }
        let start = Calendar.current.startOfDay(for: day)
        if let cache, cache.day == start, now.timeIntervalSince(cache.fetched) < 300 { return cache.events }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { !$0.isAllDay && $0.endDate > $0.startDate && !Self.declined($0) }
            .map { CalendarEvent(title: $0.title ?? "", start: $0.startDate, end: $0.endDate) }
            .filter { !$0.title.isEmpty }
            .sorted { $0.start < $1.start }
        cache = (start, now, events)
        return events
    }

    /// The meeting under way (or just ended) at `now`.
    func currentEvent(now: Date) -> CalendarEvent? {
        events(on: now, now: now).last {
            $0.start.addingTimeInterval(-Self.eventLead) <= now && now <= $0.end.addingTimeInterval(Self.eventTrail)
        }
    }

    /// The task to log a meeting as: what the person logged it as before, else `Meeting: title`.
    func label(for event: CalendarEvent) -> String {
        memory.label(forEvent: event.title) ?? "Meeting:\(event.title)"
    }

    /// The meeting as a check-in suggestion.
    func suggestion(for event: CalendarEvent, among all: [TaskSuggestion], colorHex: (String) -> String?) -> TaskSuggestion {
        let label = label(for: event)
        let (project, activity) = EntryParser.splitLabel(label)
        let known = all.first { $0.label == label }
        return TaskSuggestion(project: project, activity: activity,
                              colorHex: colorHex(project) ?? Theme.palette[0],
                              lastUsed: known?.lastUsed ?? event.start, uses: known?.uses ?? 0,
                              hint: .calendar(event))
    }

    private static func declined(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }
}
