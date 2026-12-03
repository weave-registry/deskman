# ADR-2612031000: A dock for the windows that do not fit

**Status:** Accepted
**Date:** 2026-12-03
**Drivers:** The user: "dynamic docking zones that can be dynamically created where you shrink the window within the
zone … dividing a section of the screen into different parts to try to fit all the windows onto the display, reducing
their size, minifying them, and then allowing you to click to expand them at will."

## Context

- Smart Arrange fills the grid (ADR-2610121700): five zones, or six with the second grid. A window beyond the grid is
  "left where it is, never minimized" (ADR-2610121400). It sits behind arranged windows, out of sight.
- ADR-2610121400 also set one minimum, 700 × 400 pt, for every window Deskman places. That rule is why the overflow
  had nowhere to go.

## Decision

1. **A dock is a grid zone given to small windows.** When the grid's windows outnumber its zones, Smart Arrange
   gives one zone to a dock. That zone belongs to the lowest-ranked window that is not in the middle column. The
   zone's owner and every window with no zone are shrunk into tiles inside it: equal tiles in rows and columns,
   chosen so each tile holds the largest 16:10 window, 8 pt apart (`Docking.tiles`).
2. **A tile is at least 360 × 240 pt.** This is the one exception to the 700 × 400 minimum, and it holds only inside a
   dock. If one zone cannot hold every docked window at that size, the dock grows to the zone's whole side column,
   and that zone's owner joins it. If a window still does not fit, it is left where it is, as before, and named.
3. **The dock is read from the screen, not remembered** (`Docking.find`). A dock is a side zone, or a whole side
   column, that holds two or more movable windows. None of them is in a full-size place, each is under 60% of the
   dock's area, and each starts at a corner of the tiles Deskman draws there. The test is the corner, not the
   whole frame: an app that will not shrink to its tile keeps its own size but takes the place, and the dock still
   reads. Windows piled anywhere are not a dock. Smart Arrange and Keep
   Arranged keep an existing dock where it is and keep its tiles in order. They plan the other windows around it. A
   docked window goes back to a full zone when one is free. When every window fits the grid again, the dock dissolves.
4. **A click on a docked window swaps it in** (`DockService`, `DockPort`). The window under the click takes the place
   of the least-used window in a full zone outside the dock: the least time in front over 30 minutes, then the one
   furthest back. That window takes the clicked tile. Pinned windows, meeting apps and apps Deskman leaves alone are
   never swapped. Both moves are Deskman's place (`IntentLog.deskmanPlaced`). They pin nothing, so the next Keep
   Arranged keeps the swap. The click still reaches the app.
5. **Expand on Hover leaves docked windows alone.** A dock's tiles stand in columns, and hover would read each column
   as a stack. A click is how a docked window expands.
6. **The switch:** "Dock Windows That Don't Fit" in the menu, saved with the preferences, on by default. Off, Smart
   Arrange behaves as it did before this ADR.

## Consequences

- Every window Smart Arrange may move is on screen, at full size or as a tile, up to the dock's capacity: 6 tiles in
  a 1280 × 705 zone, 15 in a 1280 × 1410 column.
- An app with a minimum size larger than a tile keeps its own size and can cover a neighbouring tile. The read-back
  names it in the decision log, as it does for any zone (ADR-2610121700).
- Two small windows that the person placed in one zone read as a dock only while there is overflow, and only if
  they start at tile corners.
- An upright display has no side column (its zones are rows), so it gets no dock: its overflow is left where it
  is, as before.

## Gate

```
scripts/gate.sh && swift test --filter DockingTests 2>&1 | grep -E "DockingTests.* passed"
```
