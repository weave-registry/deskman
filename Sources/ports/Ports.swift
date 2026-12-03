// The contracts of the hexagon (ADR-2610101046 §3). Adapters depend on this
// target alone; it re-exports the domain value types the contracts use.
@_exported import DeskmanDomain

// All ports are main-actor bound: window control on macOS is main-thread work,
// and every call here is short.

// MARK: Driven (secondary) ports — what Deskman uses.

/// The desktop's windows. Frames are top-left, y down (see `CoordinateSpace`).
@MainActor public protocol WindowControl: AnyObject, Sendable {
    /// Every standard window of every regular app, front to back. Deskman's own windows are left out.
    func windows() -> [WindowSnapshot]
    /// Primary display first.
    func displays() -> [Display]
    /// The window the person was last looking at, outside Deskman.
    func frontmostWindowID() -> WindowID?
    /// One window's frame as it is now. `windows()` may be up to a second old (ADR-2610121200).
    func frame(of id: WindowID) -> Rect?
    func setFrame(_ frame: Rect, of id: WindowID) throws
    func perform(_ action: WindowAction, on id: WindowID) throws
    func launch(app: String) throws

    /// Whether macOS lets Deskman control other apps' windows (Accessibility permission).
    var isTrusted: Bool { get }
    /// Ask macOS to show the permission prompt.
    func requestTrust()
    /// Run `body` with every action in it attributed to `origin` (the gateway, ADR-2610121800).
    func acting<T>(for origin: ActionOrigin, _ body: () throws -> T) rethrows -> T
    /// Where the window's green title-bar button is now (ADR-2611111100). Nil without one, or in native full screen.
    func greenButtonFrame(of id: WindowID) -> Rect?
    /// The windows on screen at this moment, front to back, with their frames now: fresh, where `windows()` may be
    /// a second old and in an order a click has changed since. Nil when the control cannot say.
    func onScreenNow() -> [(id: WindowID, frame: Rect)]?
}

extension WindowControl {
    /// A control without a gateway has no rules to apply: it runs the body.
    public func acting<T>(for origin: ActionOrigin, _ body: () throws -> T) rethrows -> T { try body() }

    /// From `windows()`, for controls whose list is never stale.
    public func frame(of id: WindowID) -> Rect? { windows().first { $0.id == id }?.frame }

    /// A control that cannot see title-bar buttons has none to report.
    public func greenButtonFrame(of id: WindowID) -> Rect? { nil }

    /// A control whose list is never stale: the visible windows, in its order.
    public func onScreenNow() -> [(id: WindowID, frame: Rect)]? { nil }
}

/// Names windows by what they are for (ADR-2610101542). Slow; never in a command's path.
@MainActor public protocol WindowNamer: AnyObject, Sendable {
    /// One name per window, in order: 2–5 words, with the project the window belongs to
    /// when the model sees one (ADR-2610120830). Throws when the model cannot answer.
    func names(for subjects: [NamingSubject]) async throws -> [NamedWindow]
}

/// What runs in terminal tabs now (ADR-2610101549): program names and folders,
/// never arguments. Reads; changes nothing.
@MainActor public protocol TerminalActivity: AnyObject, Sendable {
    func jobs() -> [TerminalJob]
}

/// Where the person's preferences are kept (ADR-2610120742). Not erased with the activity.
@MainActor public protocol PreferenceStore: AnyObject, Sendable {
    /// The defaults when nothing is saved yet. Throws when a saved file cannot be read.
    func load() throws -> Preferences
    func save(_ preferences: Preferences) throws
}

/// A language model that can run `WindowCommands` as tools.
@MainActor public protocol Assistant: AnyObject, Sendable {
    var availability: AssistantAvailability { get }
    /// Throws `AssistantError`.
    func reply(to text: String) async throws -> AssistantReply
    /// Forget the conversation.
    func reset()
    /// Load the model ahead of the first request.
    func prewarm()
}

// MARK: Driving (primary) ports — what may drive Deskman. Use cases implement these.

/// What the assistant's tools may do. Each call returns an outcome; none throws.
@MainActor public protocol WindowCommands: AnyObject, Sendable {
    func listWindows() -> [WindowSnapshot]
    /// The model's names for the windows it has named so far.
    func windowNames() -> [WindowID: String]
    func arrange(_ target: String, layout: Layout) -> CommandOutcome
    func act(_ action: WindowAction, on target: String) -> CommandOutcome
    func moveToNextDisplay(_ target: String) -> CommandOutcome
    /// Tile the windows of `apps`; an empty list means every visible window on the current display.
    func tile(apps: [String]) -> CommandOutcome
    /// Waits a short time for the app's first window, so a following `arrange` finds it.
    func open(app: String) async -> CommandOutcome
    /// Arrange the visible windows in zones Deskman draws (ADR-2610101523).
    /// `biggest` names the app that gets the most room; nil lets activity decide.
    func smartArrange(biggest: String?) -> CommandOutcome
}

/// What the user interface may do.
@MainActor public protocol DeskmanPort: AnyObject, Sendable {
    var status: DeskmanStatus { get }
    func requestWindowControlTrust()
    func send(_ text: String) async -> AssistantReply
    func reset()
    func prewarm()
}

/// What the snap hotkeys and drag-to-snap may do (ADR-2610101523 §4).
@MainActor public protocol SnapPort: AnyObject, Sendable {
    /// The snap zones of the display under `point`, for the drag overlay.
    func snapZones(at point: Point) -> [Rect]
    /// `zone` counts from 1, as the hotkeys do.
    func snapFrontmost(toZone zone: Int) -> CommandOutcome
    func fillFrontmost() -> CommandOutcome
    /// The mouse went down at `point`: remember the window under it.
    func beginDrag(at point: Point)
    /// True when that window has moved without changing size: a drag, not a click or a resize.
    func confirmDrag() -> Bool
    /// The zone the drop would snap to, while a confirmed drag goes on.
    func dragTarget(at point: Point) -> Int?
    /// The mouse went up. Nil when nothing was snapped.
    func endDrag(at point: Point, bypass: Bool) -> CommandOutcome?
    /// A confirmed drag has rested at `point` (ADR-2611121000): when another window sits in the zone under it, the
    /// zone splits by the dragged window's shape. The split the drop would make, or nil.
    func dragRested(at point: Point) -> ZoneSplit?
    /// The armed split as the mouse is now, its side following the mouse; nil, and disarmed, once it leaves the zone.
    func dragSplit(at point: Point) -> ZoneSplit?

    // The green button (ADR-2611111100).
    /// Note the zone each window sits in. Call it every second.
    func observe()
    /// The window whose green button is under `point`, when Deskman takes the click: the window has grown out of
    /// its zone over another. Nil leaves the click to macOS. Fast: it runs while the click waits.
    func greenButtonClaim(at point: Point) -> WindowID?
    /// Put a claimed window back in its zone.
    func returnToZone(_ id: WindowID) -> CommandOutcome
    /// The green buttons in view whose click Deskman would take now, to draw a ring on. Call it every second.
    func greenButtonHints() -> [Rect]
}

/// What the mouse may do to a stack of windows (ADR-2611111000). Points are top-left, y down.
@MainActor public protocol HoverPort: AnyObject, Sendable {
    /// Every mouse move. Cheap: it only puts the stack back when the mouse leaves it.
    func pointerMoved(to point: Point)
    /// The mouse has stayed at `point` a moment: the stacked window under it gets the room.
    func pointerRested(at point: Point)
    /// A button went down: a click, a drag or a resize. Nothing expands until it is up.
    func pointerPressed()
    func pointerReleased()
}

/// What a click may do to the dock (ADR-2612031000). Points are top-left, y down.
@MainActor public protocol DockPort: AnyObject, Sendable {
    /// The left button went down and up at `point` without moving: a click on a docked window swaps it with the
    /// least-used full-size window. Nil when the click was not on a docked window, or Deskman leaves it alone.
    func clicked(at point: Point) -> CommandOutcome?
}

/// The apps Deskman leaves alone, and the drag-to-snap switch (ADR-2610120742).
@MainActor public protocol SettingsPort: AnyObject, Sendable {
    /// Sorted.
    var floatingApps: [String] { get }
    func isFloating(_ app: String) -> Bool
    func setFloating(_ app: String, _ on: Bool) -> CommandOutcome
    /// Adds the front window's app, or removes it when it is already there.
    func toggleFloatingFrontmost() -> CommandOutcome
    var dragSnap: Bool { get }
    func setDragSnap(_ on: Bool) -> CommandOutcome
    /// Expand on Hover (ADR-2611111000).
    var hoverExpand: Bool { get }
    func setHoverExpand(_ on: Bool) -> CommandOutcome
    /// The green button puts a grown window back in its zone (ADR-2611111100).
    var greenButton: Bool { get }
    func setGreenButton(_ on: Bool) -> CommandOutcome
    /// Learn the grid from the person's moves (ADR-2610131157); off: the standard grid.
    var learnGrid: Bool { get }
    func setLearnGrid(_ on: Bool) -> CommandOutcome
    /// Dock Windows That Don't Fit (ADR-2612031000).
    var dock: Bool { get }
    func setDock(_ on: Bool) -> CommandOutcome
    /// Why the saved preferences could not be read, until the next change saves good ones.
    var problem: String? { get }
}

/// A project's windows, bound on the model's suggestion (ADR-2610120830).
@MainActor public protocol BindingPort: AnyObject, Sendable {
    /// Two apps' windows here that the model gave one project, not yet bound or declined.
    func suggestion() -> BindingSuggestion?
    func bind(_ project: String) -> CommandOutcome
    /// "Not now": never offered again.
    func decline(_ project: String) -> CommandOutcome
    func unbind(_ project: String) -> CommandOutcome
    var boundProjects: [String] { get }
    /// One look at the desktop: bound windows follow each other. Call it every second.
    func observe()
}

// MARK: Learning (ADR-2610101415)

/// Seconds since 1970. A port so tests can move time.
@MainActor public protocol TimeSource: AnyObject, Sendable {
    func now() -> Double
}

/// Where settled arrangements and the trust ledger are kept.
@MainActor public protocol ActivityStore: AnyObject, Sendable {
    func append(_ snapshot: DeskSnapshot) throws
    /// Oldest first.
    func snapshots() -> [DeskSnapshot]
    func ledger() -> TrustLedger
    func save(_ ledger: TrustLedger) throws
    func eraseAll() throws
}

/// What may drive learning: a timer calls `tick`; the person answers suggestions.
@MainActor public protocol ActivityPort: AnyObject, Sendable {
    /// Observe the desktop once. Call it every few seconds.
    func tick() -> TickResult
    var pending: Suggestion? { get }
    func accept() -> CommandOutcome
    /// Fails when the snooze could not be saved.
    @discardableResult func dismiss() -> CommandOutcome
    /// Smart Arrange with the best-fit layout. It can be undone, and earns no trust. `automatic`:
    /// Keep Arranged did it, not the person, and it never minimizes a window for being inactive.
    func smartArrange(automatic: Bool) -> CommandOutcome
    /// Keep Arranged (ADR-2610121130): Smart Arrange each time the desktop's windows change.
    var keepArranged: Bool { get }
    func setKeepArranged(_ on: Bool) -> CommandOutcome
    /// True when the windows changed and have settled: Smart Arrange now. Call it every second.
    func keepArrangedDue() -> Bool
    /// Why Keep Arranged last did or did not arrange, in words, for the trace.
    var keepArrangedState: String { get }
    /// Forget every pin: Smart Arrange may move every window again. Keep Arranged arranges at once.
    func unpinAll() -> CommandOutcome
    /// The zone template chosen, by number (ADR-2611131000); nil: automatic.
    var zoneTemplate: Int? { get }
    /// Choose zone template `number` and snap back to it: every pin forgotten, every window Deskman arranges
    /// put in one of its zones, undoably. Nil: automatic, and nothing moves. A number with no template fails.
    func useTemplate(_ number: Int?) -> CommandOutcome
    /// The last suggestion applied, by request or automatically; `undo` reverses it.
    var lastApplied: Suggestion? { get }
    /// What has been learned, one habit per app.
    func habits() -> [Habit]
    /// The desktop as the map draws it: windows, the Smart Arrange preview, habits.
    func desktopMap() -> DesktopMap
    /// "I like that": the habit's place counts as learned from now on.
    func confirm(_ habit: Habit) -> CommandOutcome
    /// Ask the model to name windows it has not named yet. Call it from a timer.
    func refreshNames() async
    /// Put back the windows the last applied suggestion moved.
    func undo() -> CommandOutcome
    var isPaused: Bool { get set }
    /// Erase every record and all earned trust.
    func forget() -> CommandOutcome
    var recordCount: Int { get }
}


public extension ActivityPort {
    /// Smart Arrange because the person asked.
    func smartArrange() -> CommandOutcome { smartArrange(automatic: false) }
}

/// One line per decision, in words, for the person (the user, 2026-10-12: "i need a log to know why
/// you are making certain decisions"). The adapter adds the time and keeps the file.
@MainActor public protocol DecisionLog: AnyObject {
    func record(_ line: String)
}
