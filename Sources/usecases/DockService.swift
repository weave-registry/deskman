import DeskmanPorts

/// The dock's click (ADR-2612031000). Smart Arrange shrinks the windows that do not fit into a dock; a click on
/// one swaps it with the least-used full-size window. The dock is read from the screen (`Docking.find`), never
/// remembered, so a click and an arrange always agree on what is docked.
@MainActor public final class DockService: DockPort {
    static let origin = ActionOrigin.person("clicking a docked window")

    private let control: any WindowControl
    private let intents: IntentLog?
    private let settings: Settings?
    private let focus: FocusTracker?
    private let arranger: SmartArranger
    /// Where each swap is explained. Set by the composition root.
    public var decisions: (any DecisionLog)?

    public init(control: any WindowControl, intents: IntentLog?, settings: Settings?, focus: FocusTracker?,
                arranger: SmartArranger) {
        self.control = control
        self.intents = intents
        self.settings = settings
        self.focus = focus
        self.arranger = arranger
    }

    public func clicked(at point: Point) -> CommandOutcome? {
        guard settings?.dock ?? false, control.isTrusted else { return nil }
        let all = control.windows()
        guard !MeetingApps.inMeeting(all),
              let under = all.first(where: { $0.isVisible && $0.frame.contains(point) }) else { return nil }
        let displays = control.displays()
        guard let display = Displays.containing(under.frame, in: displays) else { return nil }
        let candidates = movable(all, on: display, displays: displays)
        let shape = arranger.shape(on: display, among: all, displays: displays)
        let zones = ZoneGenerator.snapZones(on: display, shape: shape)
        guard let dock = Docking.find(candidates, zones: zones, on: display), dock.members.contains(under.id) else { return nil }

        // The full-size window it swaps with: outside the dock, in a place of the grid; the least time in front
        // over 30 minutes, then the one furthest back.
        let activity = focus?.windowActivity() ?? [:]
        let back = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.id, $0) })
        let full = candidates.filter { w in
            !dock.members.contains(w.id) && GridPlanner.zoneLabel(of: w.frame, on: display, shape: shape) != nil
        }
        guard let target = full.min(by: { a, b in
            let ka = activity[a.id] ?? 0, kb = activity[b.id] ?? 0
            return ka != kb ? ka < kb : (back[a.id] ?? 0) > (back[b.id] ?? 0)
        }) else {
            return .failed("No full-size window to swap \(under.app) with: every zone is pinned or left alone.")
        }
        // The list may be a second old: a click that closed the window (its red button) leaves nothing to swap.
        guard let tile = control.frame(of: under.id) else { return nil }
        let zone = control.frame(of: target.id) ?? target.frame
        do {
            try control.acting(for: Self.origin) {
                try control.setFrame(zone, of: under.id)
                try control.setFrame(tile, of: target.id)
            }
        } catch {
            return .failed("Could not swap \(under.app) in: \(error).")
        }
        let line = "Dock: you clicked \(under.app) \"\(under.title.prefix(30))\"; it takes \(target.app)'s place, "
            + "and \(target.app) goes to the dock (the least used full-size window)."
        decisions?.record(line)
        return .ok("\(under.app) swapped in; \(target.app) is docked.")
    }

    /// The windows docked now, on every display; none with the dock off. For Expand on Hover, which leaves them alone.
    public func docked(_ all: [WindowSnapshot]) -> Set<WindowID> {
        guard settings?.dock ?? false else { return [] }
        let displays = control.displays()
        var ids = Set<WindowID>()
        for display in displays {
            let zones = ZoneGenerator.snapZones(on: display, shape: arranger.shape(on: display, among: all, displays: displays))
            if let dock = Docking.find(movable(all, on: display, displays: displays), zones: zones, on: display) {
                ids.formUnion(dock.members)
            }
        }
        return ids
    }

    /// What Smart Arrange may move on `display`: visible, not left alone, not a meeting, not pinned.
    private func movable(_ all: [WindowSnapshot], on display: Display, displays: [Display]) -> [WindowSnapshot] {
        let pinned = intents?.pinned() ?? []
        return (settings?.movable(all) ?? all).filter {
            $0.isVisible && !MeetingApps.contains($0.app) && !pinned.contains($0.id)
                && Displays.containing($0.frame, in: displays) == display
        }
    }
}
