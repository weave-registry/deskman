import AppKit
import DeskmanPorts

/// The dock's click (ADR-2612031000): a listen-only event tap for the left button. A press and release in one place,
/// quickly, is a click; it goes to the port once the app under it has had it. A drag or a long press is not a click.
@MainActor public final class DockWatch {
    /// A click moves no more than this, in points.
    static let slop = 4.0
    /// And lasts no longer than this, in seconds.
    static let longest = 0.5

    private let port: any DockPort
    private let report: @MainActor (CommandOutcome) -> Void
    private var tap: CFMachPort?
    private var down: (at: Point, time: Date)?

    /// Nil when macOS refuses the event tap (no Accessibility permission). `report`: a swap that failed.
    public init?(port: any DockPort, report: @escaping @MainActor (CommandOutcome) -> Void) {
        self.port = port
        self.report = report
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp]
        let mask = types.reduce(0) { $0 | (1 << $1.rawValue) }
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: CGEventMask(mask), callback: { _, type, event, info in
            // The tap's source is on the main run loop, so this runs on the main thread.
            let watch = Unmanaged<DockWatch>.fromOpaque(info!).takeUnretainedValue()
            MainActor.assumeIsolated { watch.handle(type, event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: me) else { return nil }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        // CGEvent locations are top-left, y down: the hexagon's own convention.
        let p = Point(x: event.location.x, y: event.location.y)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            // A double click is the app's: only the first press of a run counts.
            down = event.getIntegerValueField(.mouseEventClickState) <= 1 ? (p, Date()) : nil
        case .leftMouseUp:
            guard let d = down else { return }
            down = nil
            guard abs(d.at.x - p.x) + abs(d.at.y - p.y) <= Self.slop, Date().timeIntervalSince(d.time) <= Self.longest else { return }
            // After the app has had its click, so the swap does not move the window under it mid-click.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let outcome = self.port.clicked(at: p), !outcome.succeeded else { return }
                    self.report(outcome)
                }
            }
        default:
            break
        }
    }
}
