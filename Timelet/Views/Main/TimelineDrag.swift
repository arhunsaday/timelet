import Foundation

/// Dragging a block on the day timeline: its start edge, its end edge, or the whole block.
/// Moved edges snap to the 5-minute grid and never cross the neighbouring blocks.
struct TimelineDrag: Equatable {
    enum Mode: Equatable { case start, end, move }

    static let snap: TimeInterval = 5 * 60
    static let minimumLength: TimeInterval = 60

    let mode: Mode
    let start: Date
    let end: Date
    /// The end of the block before (or the start of the visible range).
    let lower: Date
    /// The start of the block after (or now, or the end of the day).
    let upper: Date

    /// Where the block goes for a drag of `delta` seconds.
    func proposal(delta: TimeInterval) -> DateInterval {
        switch mode {
        case .start:
            let s = Self.snapped(start.addingTimeInterval(delta))
            return DateInterval(start: min(max(s, lower), end.addingTimeInterval(-Self.minimumLength)), end: end)
        case .end:
            let e = Self.snapped(end.addingTimeInterval(delta))
            return DateInterval(start: start, end: max(min(e, upper), start.addingTimeInterval(Self.minimumLength)))
        case .move:
            let length = end.timeIntervalSince(start)
            var s = Self.snapped(start.addingTimeInterval(delta))
            s = min(max(s, lower), upper.addingTimeInterval(-length))
            s = max(s, lower) // a block longer than its slot stays put
            return DateInterval(start: s, end: s.addingTimeInterval(length))
        }
    }

    static func snapped(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / snap).rounded() * snap)
    }
}
