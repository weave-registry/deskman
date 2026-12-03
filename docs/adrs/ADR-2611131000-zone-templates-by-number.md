# ADR-2611131000: Zone templates, called by number

**Status:** Accepted
**Date:** 2026-11-13
**Drivers:** The user: "add the feature that has zone templates that are called by number. And when I ask for a zone
template or I choose it in the menu, you snap back to that default template."

## Context

- Deskman has two standard grids (ADR-2610121700): the first, 1 over 2 | 3 | 4 over 5, and the second, 1 over 2 | 3 |
  4 | 5 over 6, which Smart Arrange switches to on its own once six or more windows share a wide display.
  A learned grid (ADR-2610131157, off by default) replaces both.
- The person could not name a grid. Which one was in use was decided by the window count, so a desktop that
  drifted (a hand move, a learned grid, an app opening at full height) had no one-step way back to a known layout.
- The assistant's on-device model loses accuracy with every tool it is given: a seventh tool cost it "this window"
  in other requests (`Tools.swift`, ADR-2610101501 amendment).

## Decision

1. **`ZoneTemplate`** (domain): the standard grids, numbered. Template 1 is the first grid, five zones; template 2
   the second, six zones. A template has a number, a phrase ("1 over 2 | 3 | 4 over 5") and its shape (nil for the
   first grid, whose middle is wider than its sides). Template 2 *fits* a display only where the automatic switch
   would allow it: landscape, and a quarter of the width at least the 700 pt minimum. On a display it does not fit,
   template 2 means template 1.
2. **Chosen, it is the grid.** The chosen number is a preference (`Preferences.zoneTemplate`, nil = automatic).
   It is not learned, so Forget My Activity keeps it. While one is chosen it wins over the learned grid and over the
   window-count switch. Smart Arrange, Keep Arranged, the snap keys, drag to snap and the green button all use it.
   Automatic restores the behaviour before this ADR.
3. **Choosing snaps back.** Choosing a template, even the one already in use, forgets every pin and runs Smart Arrange
   into it at once. Every window Deskman arranges goes into one of the template's zones. The result can be undone, as
   any Smart Arrange can. Apps Deskman leaves alone and meeting apps are still never moved.
4. **The menu:** Zone Template ▸ Automatic, 1: 1 over 2 | 3 | 4 over 5, 2: 1 over 2 | 3 | 4 | 5 over 6. The one in use
   is checked.
5. **Asking, without the model:** `DeskmanService` reads a request such as "zone template 2", "template two" or "use
   template #1" itself, through `ZoneTemplate.requested(in:)`, and answers it without calling the assistant. No new
   model tool (Context, third point). A number with no template ("template 7") is answered with the templates there
   are, and nothing changes.

## Consequences

- One action, menu or words, puts every window back in a known layout.
- A chosen template also stops the automatic switch to the second grid. With template 1 and eight windows, three
  windows have no zone and are left where they are, as with any grid that is full.
- Further templates are one more entry in `ZoneTemplate.all`. Each takes the next number.

## Gate

```
scripts/gate.sh && swift test --filter ZoneTemplateTests 2>&1 | grep -E "ZoneTemplateTests.* passed"
```

## Amendment 2026-12-03 — the overflow is docked

- ADR-2612031000: windows beyond the free zones are now shrunk into a dock in one side zone (or a whole side
  column), and a click swaps one in. They are left where they are only when the dock is full or switched off
  ("Dock Windows That Don't Fit").
