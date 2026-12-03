import Testing
import Foundation
import DeskmanPorts
import DeskmanUseCases

// ADR-2612031000. The user, 2026-12-03: "dynamic docking zones … where you shrink the window within the zone …
// try to fit all the windows onto the display, reducing their size, minifying them, and then allowing you to click
// to expand them at will."
// The oracle is geometry and the grid that ships (ZoneGenerator.snapZones), never Docking's own answers.

private let wide = Display(index: 0, visibleFrame: Rect(x: 0, y: 30, width: 5120, height: 1410))
/// Template 1, the first grid: 1 over 2 | 3 | 4 over 5.
private let zones = ZoneGenerator.snapZones(on: wide)
private func column(_ a: Rect, _ b: Rect) -> Rect { Rect(x: a.x, y: a.y, width: a.width, height: b.maxY - a.y) }
/// Every full-size place the first grid gives a window: a zone or a whole side column.
private let places = zones + [column(zones[0], zones[1]), column(zones[3], zones[4])]
/// The middle column, which never docks.
private let middle = zones[2]

private func win(_ id: String, _ app: String, x: Double = 600) -> WindowSnapshot {
    WindowSnapshot(id: WindowID(id), app: app, title: id, frame: Rect(x: x, y: 300, width: 800, height: 600), isMinimized: false)
}

private func near(_ a: Rect, _ b: Rect) -> Bool {
    abs(a.x - b.x) < 1 && abs(a.y - b.y) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
}

private func overlaps(_ frames: [Rect]) -> Bool {
    for i in frames.indices { for j in frames.indices where i < j {
        if (frames[i].intersection(frames[j])?.area ?? 0) >= 1 { return true }
    } }
    return false
}

/// Eight windows, none a browser: five zones, three too many. `w0` is used most, `w7` least.
private let eight = (0..<8).map { win("w\($0)", "App\($0)", x: Double($0) * 300) }

@MainActor private final class Rig {
    let clock = FakeClock()
    let control: FakeWindowControl
    let intents: IntentLog
    let recording: IntentRecordingControl
    let settings: Settings
    let focus: FocusTracker
    let arranger: SmartArranger
    let activity: ActivityService
    let dock: DockService

    init(_ windows: [WindowSnapshot] = eight, dockOn: Bool = true, focusCounts: [Int] = [40, 30, 20, 10, 5]) {
        control = FakeWindowControl(windows: windows, displays: [wide], frontmost: windows.first?.id)
        intents = IntentLog(clock: clock)
        recording = IntentRecordingControl(control, log: intents)
        settings = Settings(store: InMemoryPreferenceStore(Preferences(dock: dockOn, zoneTemplate: 1)), control: control)
        focus = FocusTracker(clock: clock)
        for (i, n) in focusCounts.enumerated() where i < windows.count {
            for _ in 0..<n { clock.t += 5; focus.record(app: windows[i].app, window: windows[i].id) }
        }
        arranger = SmartArranger(control: recording, history: nil, focus: focus, intents: intents, settings: settings)
        activity = ActivityService(control: recording, store: InMemoryActivityStore(), clock: clock, arranger: arranger,
                                   focus: focus, intents: intents, settings: settings)
        dock = DockService(control: recording, intents: intents, settings: settings, focus: focus, arranger: arranger)
    }

    /// The window list catches up with the moves, as the background read does.
    func settle() {
        control.windowList = control.windowList.map { w in
            WindowSnapshot(id: w.id, app: w.app, title: w.title, frame: control.frame(of: w.id) ?? w.frame,
                           isMinimized: w.isMinimized)
        }
        clock.t += 60
        intents.observe(control.windowList)
    }

    func frame(_ id: String) -> Rect { control.frame(of: WindowID(id))! }
    var frames: [Rect] { control.windowList.map { control.frame(of: $0.id)! } }
    /// Windows not in a full-size place of the grid.
    var small: [String] { control.windowList.filter { w in !places.contains { near($0, frame(w.id.raw)) } }.map(\.id.raw) }
    func close(_ id: String) { control.windowList.removeAll { $0.id.raw == id } }
}

@MainActor @Suite struct DockingTests {
    // MARK: Tiles

    @Test func tilesFitTheAreaWithoutOverlapAndNeverUnderTheMinimum() {
        let areas = [zones[0], column(zones[3], zones[4]), Rect(x: 100, y: 50, width: 1100, height: 900),
                     Rect(x: 0, y: 0, width: 760, height: 500)]
        for area in areas {
            let cap = Docking.capacity(of: area)
            #expect(cap >= 1, "\(area)")
            for n in 1...cap {
                let t = Docking.tiles(count: n, in: area)
                #expect(t.count == n, "\(n) in \(area)")
                #expect(t.allSatisfy { area.contains($0) }, "\(n) in \(area): a tile leaves the area")
                #expect(t.allSatisfy { $0.width >= Docking.minimumTileWidth - 0.5 && $0.height >= Docking.minimumTileHeight - 0.5 },
                        "\(n) in \(area): a tile is too small")
                #expect(!overlaps(t), "\(n) in \(area): tiles overlap")
            }
            #expect(Docking.tiles(count: cap + 1, in: area).isEmpty, "\(area) holds more than its capacity")
        }
    }

    @Test func oneTileIsTheWholeArea() {
        #expect(Docking.tiles(count: 1, in: zones[0]) == [zones[0]])
        #expect(Docking.tiles(count: 0, in: zones[0]).isEmpty)
    }

    @Test func aSideZoneHoldsAtLeastFourAndAColumnMore() {
        #expect(Docking.capacity(of: zones[0]) >= 4)
        #expect(Docking.capacity(of: column(zones[0], zones[1])) > Docking.capacity(of: zones[0]))
    }

    // MARK: Reading the dock

    @Test func windowsPiledOnEachOtherAreNotADock() {
        // The first run of this suite: two overlapping windows in the left column were kept as a "dock".
        let piled = [win("a", "A", x: 0), win("b", "B", x: 300)]
        #expect(Docking.find(piled, zones: zones, on: wide) == nil)
    }

    @Test func tilesSideBySideAreADockInTileOrder() {
        let t = Docking.tiles(count: 3, in: zones[4])
        let docked = [("c", t[2]), ("a", t[0]), ("b", t[1])].map {
            WindowSnapshot(id: WindowID($0.0), app: $0.0, title: "", frame: $0.1, isMinimized: false)
        }
        let full = WindowSnapshot(id: WindowID("m"), app: "M", title: "", frame: zones[3], isMinimized: false)
        let dock = Docking.find(docked + [full], zones: zones, on: wide)
        #expect(dock?.area == zones[4])
        #expect(dock?.members.map(\.raw) == ["a", "b", "c"])
    }

    @Test func aDockedAppThatWillNotShrinkStillLeavesADock() {
        // ADR-2610121400: an app with a minimum size takes the place and keeps its width, over its neighbour tile.
        let rig = Rig()
        rig.control.minimumWidth[WindowID("w5")] = 900
        _ = rig.activity.smartArrange()
        rig.settle()
        let tile = rig.frame("w7"), w3Zone = rig.frame("w3")
        #expect(rig.dock.clicked(at: Point(x: tile.maxX - 20, y: tile.maxY - 20))?.succeeded == true)
        #expect(near(rig.frame("w7"), w3Zone))
    }

    // MARK: Smart Arrange docks what does not fit

    @Test func everyWindowIsOnScreenAndNoneOverlaps() {
        let rig = Rig()
        let outcome = rig.activity.smartArrange()
        #expect(outcome.succeeded, "\(outcome.message)")
        // Every window was moved somewhere: none was left behind the others.
        #expect(Set(rig.control.frames.map(\.0.raw)) == Set(eight.map(\.id.raw)))
        #expect(!overlaps(rig.frames))
        #expect(rig.frames.allSatisfy { wide.visibleFrame.contains($0) })
        #expect(!outcome.message.contains("No room"), "\(outcome.message)")
        #expect(!rig.control.actions.contains { $0.0 == .minimize })
    }

    @Test func theDockIsOneSideZoneAndTheRestAreFullZones() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        let docked = rig.small
        #expect(docked.count == 4, "\(docked)")
        // All in one side zone, never the middle.
        let home = zones.filter { z in docked.allSatisfy { z.contains(rig.frame($0)) } }
        #expect(home.count == 1 && home.first != middle, "\(docked.map(rig.frame))")
        // The most used windows are full size; the least used are docked.
        for id in ["w0", "w1", "w2", "w3"] { #expect(!docked.contains(id), "\(id) was docked") }
        for id in ["w5", "w6", "w7"] { #expect(docked.contains(id), "\(id) was not docked") }
        #expect(rig.frames.allSatisfy { $0.width >= Docking.minimumTileWidth - 0.5 && $0.height >= Docking.minimumTileHeight - 0.5 })
    }

    @Test func anotherArrangeKeepsTheDockAsItIs() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        rig.settle()
        let before = rig.control.frames.count
        let again = rig.activity.smartArrange()
        #expect(rig.control.frames.count == before, "moved: \(rig.control.frames.dropFirst(before).map(\.0.raw))")
        #expect(again.message.contains("already arranged"), "\(again.message)")
    }

    @Test func aDockedWindowGetsAFullZoneWhenOneIsFree() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        rig.settle()
        let docked = Set(rig.small)
        rig.close("w1")
        _ = rig.activity.smartArrange()
        rig.settle()
        let promoted = docked.subtracting(rig.small)
        #expect(promoted.count == 1, "promoted \(promoted)")
        #expect(rig.small.count == 3, "\(rig.small)")
        #expect(!overlaps(rig.frames))
    }

    @Test func theDockDissolvesWhenEveryWindowFits() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        rig.settle()
        for id in ["w5", "w6", "w7"] { rig.close(id) }
        _ = rig.activity.smartArrange()
        rig.settle()
        #expect(rig.small.isEmpty, "\(rig.small)")
        #expect(rig.frames.allSatisfy { $0.width >= ZonePlanner.minimumWidth - 0.5 && $0.height >= ZonePlanner.minimumHeight - 0.5 })
    }

    @Test func tooManyForAZoneTakeTheWholeColumn() {
        let twelve = (0..<12).map { win("w\($0)", "App\($0)", x: Double($0) * 200) }
        let rig = Rig(twelve)
        let outcome = rig.activity.smartArrange()
        #expect(!overlaps(rig.frames))
        let docked = rig.small
        #expect(docked.count > Docking.capacity(of: zones[0]), "\(docked)")
        let home = [column(zones[0], zones[1]), column(zones[3], zones[4])].filter { c in docked.allSatisfy { c.contains(rig.frame($0)) } }
        #expect(home.count == 1, "\(docked.map(rig.frame))")
        #expect(!outcome.message.contains("No room"), "\(outcome.message)")
    }

    @Test func withTheDockOffTheOverflowIsLeftWhereItIs() {
        let rig = Rig(dockOn: false)
        let outcome = rig.activity.smartArrange()
        #expect(outcome.message.contains("No room"), "\(outcome.message)")
        #expect(rig.control.frames.count == 5)
    }

    // MARK: A click swaps a docked window in

    @Test func aClickOnATileSwapsItWithTheLeastUsedFullWindow() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        rig.settle()
        let tile = rig.frame("w6"), w3Zone = rig.frame("w3")
        let outcome = rig.dock.clicked(at: Point(x: tile.midX, y: tile.midY))
        #expect(outcome?.succeeded == true, "\(outcome?.message ?? "nil")")
        #expect(near(rig.frame("w6"), w3Zone))
        #expect(near(rig.frame("w3"), tile))
        rig.settle()
        #expect(rig.intents.pinned().isEmpty, "a swap pinned \(rig.intents.pinned())")
        // Kept: the next arrange leaves the swap as it is.
        let before = rig.control.frames.count
        _ = rig.activity.smartArrange()
        #expect(rig.control.frames.count == before, "moved: \(rig.control.frames.dropFirst(before).map(\.0.raw))")
    }

    @Test func aPinnedWindowIsNeverSwappedOut() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        rig.settle()
        rig.intents.personPlaced(WindowID("w3"))
        let tile = rig.frame("w6"), w2Zone = rig.frame("w2"), w3Zone = rig.frame("w3")
        _ = rig.dock.clicked(at: Point(x: tile.midX, y: tile.midY))
        #expect(near(rig.frame("w3"), w3Zone))
        #expect(near(rig.frame("w6"), w2Zone))
    }

    @Test func aClickOutsideTheDockDoesNothing() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        rig.settle()
        let before = rig.control.frames.count
        let z = rig.frame("w0")
        #expect(rig.dock.clicked(at: Point(x: z.midX, y: z.midY)) == nil)
        #expect(rig.control.frames.count == before)
    }

    @Test func withTheDockOffAClickDoesNothing() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        rig.settle()
        _ = rig.settings.setDock(false)
        let before = rig.control.frames.count
        let tile = rig.frame("w6")
        #expect(rig.dock.clicked(at: Point(x: tile.midX, y: tile.midY)) == nil)
        #expect(rig.control.frames.count == before)
    }

    // MARK: Hover leaves the dock alone

    @Test func hoverNeverExpandsADockedWindow() {
        let rig = Rig()
        _ = rig.activity.smartArrange()
        rig.settle()
        let hover = HoverService(control: rig.recording, intents: rig.intents, settings: rig.settings, dock: rig.dock)
        let before = rig.control.frames.count
        for id in rig.small {
            let t = rig.frame(id)
            hover.pointerRested(at: Point(x: t.midX, y: t.midY))
        }
        #expect(rig.control.frames.count == before, "hover moved \(rig.control.frames.dropFirst(before).map(\.0.raw))")
    }

    // MARK: The switch

    @Test func theSwitchIsOnByDefaultAndSaved() throws {
        let old = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(old.dock)
        let store = InMemoryPreferenceStore()
        let settings = Settings(store: store, control: nil)
        #expect(settings.dock)
        #expect(settings.setDock(false).succeeded)
        #expect(Settings(store: store, control: nil).dock == false)
    }
}
