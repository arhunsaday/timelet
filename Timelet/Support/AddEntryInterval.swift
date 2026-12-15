import Foundation

/// What an "Add time" When field means: a range (`9-10:30`, `2pm to 3pm`) or a duration (`45m`),
/// optionally led by a day (`yesterday 9-10`). A duration today ends at `endToday`; on another
/// day it starts at `startOn(thatDay)`.
enum AddEntryInterval {
    static func parse(_ text: String, day: Date, now: Date, endToday: Date,
                      startOn: (Date) -> Date, calendar: Calendar = .current) -> DateInterval? {
        let typed = EntryParser.leadingDay(text, now: now, calendar: calendar)
        let day = typed?.day ?? day
        let when = typed?.rest ?? text
        let dayStart = calendar.startOfDay(for: day)
        if let range = DurationParser.timeRange(from: when) {
            return DateInterval(start: dayStart.addingTimeInterval(TimeInterval(range.start * 60)),
                                end: dayStart.addingTimeInterval(TimeInterval(range.end * 60)))
        }
        guard let seconds = DurationParser.seconds(from: when) else { return nil }
        if calendar.isDate(day, inSameDayAs: now) {
            return DateInterval(start: endToday.addingTimeInterval(-seconds), end: endToday)
        }
        return DateInterval(start: startOn(dayStart), duration: seconds)
    }
}
