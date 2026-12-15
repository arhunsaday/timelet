import AppKit

/// The menu-bar glyph: Timelet's stopwatch as a template image, so it follows the menu bar's
/// light or dark appearance. While tracking, the wedge fills up until the next check-in.
enum MenuBarIcon {
    enum State: Hashable {
        case idle
        /// Share of the check-in interval gone by; 1 when no check-in is coming.
        case tracking(progress: Double)
        case paused
        /// Share of the focus session still to go.
        case focusing(remaining: Double)
        case onBreak
    }

    /// Wedge positions per turn: the image changes every 2.5% of the way, not every second.
    static let steps = 40.0

    static func state(running: Bool, paused: Bool, focusing: Bool, onBreak: Bool,
                      nextAsk: Date?, askInterval: TimeInterval,
                      focusRemaining: TimeInterval, focusLength: TimeInterval, now: Date) -> State {
        if onBreak { return .onBreak }
        if focusing { return .focusing(remaining: quantized(focusLength > 0 ? focusRemaining / focusLength : 0)) }
        if paused { return .paused }
        guard running else { return .idle }
        guard let nextAsk, askInterval > 0 else { return .tracking(progress: 1) }
        return .tracking(progress: quantized(1 - nextAsk.timeIntervalSince(now) / askInterval))
    }

    private static func quantized(_ value: Double) -> Double {
        (min(max(value, 0), 1) * steps).rounded() / steps
    }

    @MainActor private static var cache: [State: NSImage] = [:]

    @MainActor static func image(_ state: State) -> NSImage {
        if let image = cache[state] { return image }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            draw(state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Timelet"
        cache[state] = image
        return image
    }

    private static let center = NSPoint(x: 9, y: 10.4)

    private static func draw(_ state: State) {
        NSColor.black.set()
        NSBezierPath(roundedRect: NSRect(x: 7.3, y: 0.9, width: 3.4, height: 2), xRadius: 0.7, yRadius: 0.7).fill()

        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - 6.3, y: center.y - 6.3, width: 12.6, height: 12.6))
        ring.lineWidth = 1.6
        if state == .onBreak { ring.setLineDash([2.2, 1.7], count: 2, phase: 0) }
        ring.stroke()

        switch state {
        case .idle, .onBreak:
            break
        case .tracking(let progress):
            wedge(progress)
        case .focusing(let remaining):
            wedge(remaining)
            let inner = NSBezierPath(ovalIn: NSRect(x: center.x - 4.1, y: center.y - 4.1, width: 8.2, height: 8.2))
            inner.lineWidth = 0.8
            inner.stroke()
        case .paused:
            for x in [6.75, 9.75] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 7.9, width: 1.5, height: 5), xRadius: 0.5, yRadius: 0.5).fill()
            }
        }
    }

    /// A pie slice clockwise from twelve o'clock.
    private static func wedge(_ fraction: Double) {
        guard fraction > 0 else { return }
        let path = NSBezierPath()
        path.move(to: center)
        path.line(to: NSPoint(x: center.x, y: center.y - 4.1))
        // Flipped coordinates: clockwise on screen is increasing angle here, from -90°.
        path.appendArc(withCenter: center, radius: 4.1, startAngle: -90, endAngle: -90 + 360 * fraction, clockwise: false)
        path.close()
        path.fill()
    }
}
