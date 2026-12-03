import Testing
import Foundation
import DeskmanPorts
import DeskmanUseCases

// ADR-2611131000. The user, 2026-11-13: "zone templates that are called by number. And when I ask for a zone
// template or I choose it in the menu, you snap back to that default template."
// The oracle is the grids that already ship (ZoneGenerator.snapZones, GridShape.six), not ZoneTemplate's own.

private let wide = Display(index: 0, visibleFrame: Rect(x: 0, y: 30, width: 5120, height: 1410))
private let narrow = Display(index: 0, visibleFrame: Rect(x: 0, y: 30, width: 2560, height: 1410))
private let five = ZoneGenerator.snapZones(on: wide)
private let six = ZoneGenerator.snapZones(on: wide, shape: .six)

private func column(_ a: Rect, _ b: Rect) -> Rect { Rect(x: a.x, y: a.y, width: a.width, height: b.maxY - a.y) }
/// Every place the first grid gives a window: a zone, or a whole side column.
private let fivePlaces = five + [column(five[0], five[1]), column(five[3], five[4])]
private let sixPlaces = six + [column(six[0], six[1]), column(six[4], six[5])]

private func win(_ id: String, _ app: String, x: Double = 600) -> WindowSnapshot {
    WindowSnapshot(id: WindowID(id), app: app, title: id, frame: Rect(x: x, y: 300, width: 800, height: 600), isMinimized: false)
}

private func near(_ a: Rect, _ b: Rect) -> Bool {
    abs(a.x - b.x) < 1 && abs(a.y - b.y) < 1 && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
}

@MainActor @Suite struct ZoneTemplateTests {
    // MARK: The templates

    @Test func templatesAreNumberedFromOne() {
        #expect(ZoneTemplate.all.map(\.number) == Array(1...ZoneTemplate.all.count))
        #expect(ZoneTemplate.all.count >= 2)
    }

    @Test func templateOneIsTheFirstGridAndTwoTheSecond() {
        #expect(ZoneGenerator.snapZones(on: wide, shape: ZoneTemplate.numbered(1)!.shape) == five)
        #expect(ZoneGenerator.snapZones(on: wide, shape: ZoneTemplate.numbered(2)!.shape) == six)
        #expect(ZoneTemplate.numbered(0) == nil && ZoneTemplate.numbered(9) == nil)
    }

    // MARK: Asked for in words

    @Test func aRequestNamesItsTemplate() {
        let asked: [(String, Int)] = [
            ("zone template 2", 2), ("Zone Template 1", 1), ("template two", 2), ("use template #1", 1),
            ("switch to template 2 please", 2), ("go back to zone template one", 1), ("template 7", 7),
            ("snap to template number 2", 2),
        ]
        for (text, n) in asked { #expect(ZoneTemplate.requested(in: text) == n, "\(text)") }
    }

    @Test func otherRequestsAreNotTemplates() {
        for text in ["arrange my windows", "templates", "open the template", "put Safari on the left", "zone 2", ""] {
            #expect(ZoneTemplate.requested(in: text) == nil, "\(text)")
        }
    }

    // MARK: Chosen, it is the grid

    @Test func templateOneStopsTheSwitchToSixZones() {
        #expect(GridPlanner.shape(windows: 8, on: wide, learned: nil, template: ZoneTemplate.numbered(1)) == nil)
    }

    @Test func templateTwoHoldsWithFewWindows() {
        #expect(GridPlanner.shape(windows: 2, on: wide, learned: nil, template: ZoneTemplate.numbered(2)) == .six)
    }

    @Test func aTemplateWinsOverTheLearnedGrid() {
        let learned = GridShape(rows: [1, 1, 1])
        #expect(GridPlanner.shape(windows: 3, on: wide, learned: learned, template: ZoneTemplate.numbered(1)) == nil)
        #expect(GridPlanner.grids(on: wide, learned: learned, template: ZoneTemplate.numbered(2)) == [six])
    }

    @Test func templateTwoOnADisplayTooNarrowIsTemplateOne() {
        #expect(GridPlanner.shape(windows: 8, on: narrow, learned: nil, template: ZoneTemplate.numbered(2)) == nil)
    }

    @Test func noTemplateKeepsTheAutomaticSwitch() {
        #expect(GridPlanner.shape(windows: 8, on: wide, learned: nil, template: nil) == .six)
        #expect(GridPlanner.shape(windows: 3, on: wide, learned: nil, template: nil) == nil)
    }

    // MARK: Choosing snaps back

    func make(_ windows: [WindowSnapshot], template: Int? = nil)
        -> (ActivityService, FakeWindowControl, InMemoryPreferenceStore, IntentLog, Settings) {
        let control = FakeWindowControl(windows: windows, displays: [wide], frontmost: windows.first?.id)
        let store = InMemoryPreferenceStore(Preferences(floatingApps: [], zoneTemplate: template))
        let settings = Settings(store: store, control: control)
        let intents = IntentLog(clock: FakeClock())
        let service = ActivityService(control: control, store: InMemoryActivityStore(), clock: FakeClock(),
                                      arranger: SmartArranger(control: control, history: nil, intents: intents,
                                                              settings: settings),
                                      intents: intents, settings: settings)
        return (service, control, store, intents, settings)
    }

    private let apps = ["iTerm2", "Slack", "Firefox", "Mail", "Notes", "Xcode"]

    @Test func choosingTemplateTwoPutsSixWindowsInItsSixZones() {
        let (service, control, store, _, settings) = make(apps.enumerated().map { win("w\($0.offset)", $0.element, x: Double($0.offset) * 100) })
        let outcome = service.useTemplate(2)
        #expect(outcome.succeeded, "\(outcome.message)")
        #expect(store.saved?.zoneTemplate == 2 && settings.zoneTemplate?.number == 2)
        let landed = control.windowList.map { control.frame(of: $0.id)! }
        for f in landed { #expect(six.contains { near($0, f) }, "\(f) is not a zone of template 2") }
        #expect(Set(landed.map { "\(Int($0.x)),\(Int($0.y))" }).count == 6, "two windows share a zone")
    }

    @Test func choosingTemplateOneSnapsBackFromTheSecondGrid() {
        let ws = apps.enumerated().map { win("w\($0.offset)", $0.element, x: Double($0.offset) * 100) }
        let (service, control, _, _, _) = make(ws)
        _ = service.useTemplate(2)
        let outcome = service.useTemplate(1)
        #expect(outcome.succeeded, "\(outcome.message)")
        // Six windows, five zones: every zone of template 1 is filled. One holds a dock of two tiles: the window
        // with no zone and the zone's own (ADR-2612031000; before it, the sixth was left where it was).
        // Without a template, six would take the second grid.
        let landed = ws.map { control.frame(of: $0.id)! }
        for zone in five {
            #expect(landed.contains { near($0, zone) } || landed.filter { zone.contains($0) }.count == 2,
                    "\(zone) is neither a window's nor the dock: \(landed)")
        }
        #expect(five.filter { zone in landed.filter { zone.contains($0) && !near($0, zone) }.count == 2 }.count == 1,
                "not exactly one dock: \(landed)")
        #expect(!landed.contains { f in six[2...3].contains { near($0, f) } }, "a window is still in template 2's middle")
        #expect(outcome.message.contains("Docked 2"), "\(outcome.message)")
        // Without a template, six windows would have taken the second grid.
        #expect(service.zoneTemplate == 1)
    }

    @Test func choosingATemplateMovesAPinnedWindowToo() {
        let ws = [win("a", "iTerm2", x: 37), win("b", "Firefox", x: 1900)]
        let (service, control, _, intents, _) = make(ws)
        intents.personPlaced(WindowID("a"))
        #expect(intents.pinned().contains(WindowID("a")))
        _ = service.useTemplate(1)
        #expect(intents.pinned().isEmpty)
        let a = control.frame(of: WindowID("a"))!
        #expect(fivePlaces.contains { near($0, a) }, "the pinned window stayed at \(a)")
    }

    @Test func choosingTheTemplateInUseStillSnapsBack() {
        let (service, control, _, _, _) = make([win("a", "iTerm2", x: 37), win("b", "Firefox", x: 1900)], template: 1)
        _ = service.useTemplate(1)
        let a = control.frame(of: WindowID("a"))!
        #expect(fivePlaces.contains { near($0, a) })
    }

    @Test func anUnknownNumberChangesNothing() {
        let (service, control, store, _, _) = make([win("a", "iTerm2")], template: 2)
        let outcome = service.useTemplate(7)
        #expect(!outcome.succeeded)
        #expect(outcome.message.contains("1") && outcome.message.contains("2"), "\(outcome.message)")
        #expect(store.saved?.zoneTemplate == 2 && control.frames.isEmpty)
    }

    @Test func automaticMovesNothingAndForgetsTheChoice() {
        let (service, control, store, _, _) = make([win("a", "iTerm2")], template: 2)
        #expect(service.useTemplate(nil).succeeded)
        #expect(store.saved?.zoneTemplate == nil && service.zoneTemplate == nil && control.frames.isEmpty)
    }

    @Test func aSavedChoiceOutlivesARestart() {
        let store = InMemoryPreferenceStore(Preferences(zoneTemplate: 2))
        #expect(Settings(store: store, control: nil).zoneTemplate?.number == 2)
    }

    @Test func olderPreferenceFilesMeanAutomatic() throws {
        let old = #"{"floatingApps":[],"dragSnap":true}"#
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        #expect(decoded.zoneTemplate == nil)
    }

    // MARK: The snap keys follow it

    @Test func theSnapKeysUseTheChosenTemplate() {
        let fake = FakeWindowControl(windows: [win("w", "Warp")], displays: [wide], frontmost: WindowID("w"))
        let settings = Settings(store: InMemoryPreferenceStore(Preferences(zoneTemplate: 2)), control: fake)
        let grid = LearnedGrid(history: InMemoryActivityStore(), clock: FakeClock(), settings: settings)
        let snap = SnapService(control: fake, intents: nil, settings: settings, grid: grid)
        #expect(snap.snapFrontmost(toZone: 6).succeeded)
        #expect(fake.frames.map(\.1) == [six[5]])

        let one = Settings(store: InMemoryPreferenceStore(Preferences(zoneTemplate: 1)), control: fake)
        let snapOne = SnapService(control: fake, intents: nil, settings: one,
                                  grid: LearnedGrid(history: InMemoryActivityStore(), clock: FakeClock(), settings: one))
        #expect(!snapOne.snapFrontmost(toZone: 6).succeeded)
    }

    // MARK: Asked for in the chat, without the model

    @Test func theChatChoosesATemplateWithoutTheModel() async {
        let (service, control, store, _, _) = make([win("a", "iTerm2", x: 37), win("b", "Firefox", x: 1900)])
        let assistant = FakeAssistant()
        let deskman = DeskmanService(assistant: assistant, control: control, templates: service)
        let reply = await deskman.send("zone template 2")
        #expect(assistant.prompts.isEmpty, "the model was asked")
        #expect(store.saved?.zoneTemplate == 2)
        #expect(reply.text.contains("2"), "\(reply.text)")
        #expect(reply.actions.count == 1 && reply.actions[0].succeeded)
    }

    @Test func otherChatStillGoesToTheModel() async {
        let (service, control, _, _, _) = make([win("a", "iTerm2")])
        let assistant = FakeAssistant()
        let deskman = DeskmanService(assistant: assistant, control: control, templates: service)
        _ = await deskman.send("put Safari on the left")
        #expect(assistant.prompts == ["put Safari on the left"])
    }
}
