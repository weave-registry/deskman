// A dock for the windows that do not fit (ADR-2612031000). When the grid's windows outnumber its zones,
// one side zone holds the overflow as small tiles; a click swaps a tile in. Screen coordinates, top-left
// origin, y down.

public enum Docking {
    /// The smallest tile: the one exception to the 700 × 400 minimum, and only inside a dock.
    public static let minimumTileWidth = 360.0
    public static let minimumTileHeight = 240.0
    /// Between tiles, in points.
    public static let gap = 8.0
    /// Tiles are chosen to hold the largest window of this shape: most windows are wider than tall.
    static let aspect = 1.6
    /// How far a tile may stray past its dock and still be in it (an app settling).
    static let tolerance = 16.0
    /// A window covering more of the dock than this is not a tile.
    static let maxShare = 0.6

    /// A dock: the place it stands in (a side zone, or a whole side column) and its windows, in tile order.
    public struct Dock: Equatable, Sendable {
        public let area: Rect
        public let members: [WindowID]

        public init(area: Rect, members: [WindowID]) {
            self.area = area
            self.members = members
        }
    }

    // MARK: Tiles

    /// How many tiles of at least the minimum size `area` holds.
    public static func capacity(of area: Rect) -> Int {
        let cols = Int(((area.width + gap) / (minimumTileWidth + gap)).rounded(.down) + 1e-9)
        let rows = Int(((area.height + gap) / (minimumTileHeight + gap)).rounded(.down) + 1e-9)
        return max(0, cols) * max(0, rows)
    }

    /// `count` equal tiles in `area`, row by row, left to right, each holding the largest 16:10 window
    /// there is room for. Empty when `count` is 0 or more than `area` holds.
    public static func tiles(count n: Int, in area: Rect) -> [Rect] {
        guard n > 0 else { return [] }
        if n == 1 { return capacity(of: area) >= 1 ? [area] : [] }
        var best: (cols: Int, w: Double, h: Double, score: Double)?
        for cols in 1...n {
            let rows = (n + cols - 1) / cols
            let w = (area.width - gap * Double(cols - 1)) / Double(cols)
            let h = (area.height - gap * Double(rows - 1)) / Double(rows)
            guard w >= minimumTileWidth - 0.5, h >= minimumTileHeight - 0.5 else { continue }
            let score = min(w, h * aspect)
            if best == nil || score > best!.score + 1e-9 { best = (cols, w, h, score) }
        }
        guard let b = best else { return [] }
        return (0..<n).map { i in
            Rect(x: area.x + Double(i % b.cols) * (b.w + gap), y: area.y + Double(i / b.cols) * (b.h + gap),
                 width: b.w, height: b.h)
        }
    }

    // MARK: Reading a dock from the screen

    /// The places a dock may stand on a grid: each zone outside the middle column, then each such column whole.
    static func areas(_ zones: [Rect], on display: Display) -> [Rect] {
        guard !zones.isEmpty else { return [] }
        let (columns, middle) = GridPlanner.columns(of: zones, on: display)
        let sides = columns.indices.filter { $0 != middle }
        return sides.flatMap { columns[$0] } + sides.filter { columns[$0].count > 1 }.map { GridPlanner.whole(columns[$0]) }
    }

    /// Every full-size place of the grid: a zone, or a whole column.
    static func fullPlaces(_ zones: [Rect], on display: Display) -> [Rect] {
        guard !zones.isEmpty else { return [] }
        let (columns, _) = GridPlanner.columns(of: zones, on: display)
        return zones + columns.filter { $0.count > 1 }.map(GridPlanner.whole)
    }

    /// The dock on screen now, if there is one: the side place of `zones` that holds the most windows in no
    /// full-size place of the grid, each starting at a corner of the tiles Deskman draws there, two at least.
    /// Its members are in tile order.
    ///
    /// The corner, not the whole frame: an app that will not go as small as its tile keeps its own size but takes
    /// the place (ADR-2610121400), and must not break the dock. Windows piled anywhere are not a dock.
    public static func find(_ windows: [WindowSnapshot], zones: [Rect], on display: Display) -> Dock? {
        let full = fullPlaces(zones, on: display)
        let small = windows.filter { w in w.isVisible && !full.contains { GridPlanner.near(w.frame, $0) } }
        var best: (area: Rect, members: [WindowSnapshot])?
        for a in areas(zones, on: display) {
            let inside = small.filter { a.contains(Point(x: $0.frame.x + 1, y: $0.frame.y + 1)) && $0.frame.area < maxShare * a.area }
            guard inside.count >= 2, aligned(inside.map(\.frame), in: a) else { continue }
            // Ties keep the first: a zone before its whole column.
            if inside.count >= 2, inside.count > (best?.members.count ?? 0) { best = (a, inside) }
        }
        guard let best else { return nil }
        let ordered = best.members.sorted { ($0.frame.y.rounded(), $0.frame.x) < ($1.frame.y.rounded(), $1.frame.x) }
        return Dock(area: best.area, members: ordered.map(\.id))
    }

    /// Whether every frame starts at its own corner of one tiling of `area`: the tiles for some count, from these
    /// frames' count up to all the area holds (a dock a window has left keeps its tiles until the next arrange).
    static func aligned(_ frames: [Rect], in area: Rect) -> Bool {
        guard frames.count <= capacity(of: area) else { return false }
        return (frames.count...max(frames.count, capacity(of: area))).contains { k in
            let corners = tiles(count: k, in: area)
            var used = Set<Int>()
            return frames.allSatisfy { f in
                guard let i = corners.indices.first(where: { !used.contains($0)
                    && abs(corners[$0].x - f.x) <= tolerance && abs(corners[$0].y - f.y) <= tolerance }) else { return false }
                used.insert(i)
                return true
            }
        }
    }

    // MARK: Planning

    public struct Result: Equatable, Sendable {
        /// Full-size places and tiles, in rank order.
        public let placements: [GridPlanner.Placement]
        /// No place even in the dock: left where they are, never minimized.
        public let leftAlone: [WindowSnapshot]
        public let dock: Dock?

        /// As a plan Smart Arrange carries out: each tile labelled as the dock's.
        public func zonePlan(on display: Display, shape: GridShape? = nil) -> ZonePlan {
            let plan = GridPlanner.Result(placements: placements, leftAlone: leftAlone).zonePlan(on: display, shape: shape)
            guard let dock else { return plan }
            let docked = Set(dock.members)
            let label = "the dock (\(dock.members.count))"
            let placed = plan.placements.map { p in
                docked.contains(p.window.id) ? ZonePlacement(window: p.window, zone: Zone(label: label, rect: p.zone.rect), frame: p.frame) : p
            }
            return ZonePlan(layout: ZoneLayout(name: "Grid", zones: placed.map(\.zone)), placements: placed, unplaced: plan.unplaced)
        }
    }

    /// The grid's plan (`GridPlanner.plan`), with a dock for what does not fit.
    ///
    /// 1. Everything fits: the grid's plan, and no dock. A dock on screen dissolves.
    /// 2. A dock is on screen: it stays where it is, with its tiles in order. The other windows are planned around
    ///    it. A docked window takes a full zone when one is free; new overflow joins the dock at the end.
    /// 3. Else the lowest-ranked window outside the middle column gives up its place to a new dock, and joins it.
    /// 4. More than the place holds: it grows to its whole side column, whose other windows join it first.
    ///    What still does not fit is left alone.
    /// `docking` off: the grid's plan alone, as before ADR-2612031000.
    public static func plan(_ ranked: [WindowSnapshot], on display: Display, kept: [Rect],
                            center: WindowID? = nil, shape: GridShape? = nil, docking: Bool = true) -> Result {
        let full = GridPlanner.plan(ranked, on: display, kept: kept, center: center, shape: shape)
        let none = Result(placements: full.placements, leftAlone: full.leftAlone, dock: nil)
        guard docking, !full.leftAlone.isEmpty else { return none }
        let zones = ZoneGenerator.snapZones(on: display, shape: shape)
        guard !zones.isEmpty else { return none }

        if let existing = find(ranked, zones: zones, on: display) {
            let members = Set(existing.members)
            let grid = GridPlanner.plan(ranked.filter { !members.contains($0.id) } + ranked.filter { members.contains($0.id) },
                                        on: display, kept: kept + [existing.area], center: center, shape: shape)
            guard !grid.leftAlone.isEmpty else {
                return Result(placements: grid.placements, leftAlone: [], dock: nil)
            }
            let left = Set(grid.leftAlone.map(\.id))
            let byID = Dictionary(uniqueKeysWithValues: ranked.map { ($0.id, $0) })
            let docked = existing.members.filter(left.contains).compactMap { byID[$0] }
                + grid.leftAlone.filter { !members.contains($0.id) }
            return settle(existing.area, placements: grid.placements, docked: docked, ranked: ranked,
                          zones: zones, kept: kept, on: display)
        }

        let (columns, middle) = GridPlanner.columns(of: zones, on: display)
        let middleX = columns[middle][0].x
        guard let owner = full.placements.last(where: { abs($0.frame.x - middleX) > 0.5 }) else { return none }
        return settle(owner.frame, placements: full.placements.filter { $0.window.id != owner.window.id },
                      docked: [owner.window] + full.leftAlone, ranked: ranked, zones: zones, kept: kept, on: display)
    }

    private static func settle(_ start: Rect, placements: [GridPlanner.Placement], docked: [WindowSnapshot],
                               ranked: [WindowSnapshot], zones: [Rect], kept: [Rect], on display: Display) -> Result {
        var area = start, placements = placements, docked = docked
        // Grow to the whole column when the zone is too small, and every other zone of it is a full window's.
        let (columns, middle) = GridPlanner.columns(of: zones, on: display)
        if docked.count > capacity(of: area),
           let c = columns.indices.first(where: { $0 != middle && columns[$0].count > 1 && columns[$0].contains(area) }) {
            let whole = GridPlanner.whole(columns[c])
            let others = columns[c].filter { $0 != area }
            let mates = others.compactMap { z in placements.first { $0.frame == z } }
            let blocked = others.contains { z in kept.contains { ($0.intersection(z)?.area ?? 0) > 0.1 * z.area } }
            if mates.count == others.count, !blocked, capacity(of: whole) > capacity(of: area) {
                let ids = Set(mates.map(\.window.id))
                placements.removeAll { ids.contains($0.window.id) }
                docked = mates.map(\.window) + docked
                area = whole
            }
        }
        let fit = Array(docked.prefix(capacity(of: area)))
        let tiles = self.tiles(count: fit.count, in: area)
        placements += zip(fit, tiles).map { GridPlanner.Placement(window: $0, frame: $1) }
        let rank = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1.id, $0) })
        placements.sort { (rank[$0.window.id] ?? .max) < (rank[$1.window.id] ?? .max) }
        return Result(placements: placements, leftAlone: Array(docked.dropFirst(fit.count)),
                      dock: fit.count >= 2 ? Dock(area: area, members: fit.map(\.id)) : nil)
    }
}
