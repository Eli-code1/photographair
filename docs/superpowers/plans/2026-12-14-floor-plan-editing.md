# Fixing the Camera-Only Room on Its Floor Plan: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A full-screen floor plan editor on the camera-only scan's result screen that fixes walls, corners, steps,
furniture, doors, windows and the ceiling height, saved as a "Fixed" method beside the scan's own.

**Architecture:** A pure value type `RGBPlan` (no SwiftUI) holds the room as a closed square-cornered outline of
corners, plus furniture pieces and openings anchored to walls, with every edit as a mutating method that returns
whether it applied; a harness checks it. `LocalRGBPlanEditor` (SwiftUI Canvas plus gestures) draws the plan, hit
tests touches and calls those methods, with undo by plan snapshots. The result screen opens the editor and saves
its output as a `RGBScanResult.Method` named "Fixed".

**Tech Stack:** Swift, SwiftUI (Canvas, gestures, sheets), UIKit haptics, SceneKit (existing 3D view), DEBUG only.

**Spec:** docs/superpowers/specs/2026-12-14-floor-plan-editing-design.md

## Global Constraints

- DEBUG only, like every camera-only file (`#if DEBUG` around each file).
- Walls stay square: every wall runs along the room's x or y axis (the fit's own frame, metres).
- Touch targets: the nearest item within 22 points is hit; handles are at least 44 points to touch.
- Snapping: 1 cm slow, 5 cm fast; a wall lines up with a parallel wall within 0.10 m; a furniture edge with a wall
  face within 0.10 m; a turn snaps at every quarter turn and to the nearest wall's direction within 5 degrees.
- Furniture kinds: storage, table, bed, chair, sofa, toilet, sink, refrigerator, oven, television, stairs, object
  (shown as "Other").
- Texts: Title Case buttons (Edit Room, Set Length, Apply, Split Wall, Remove Step, Delete, Add, Undo, Redo, Done,
  Reset to Scan, Furniture, Door, Window), no em dash, no "please", none of the words tracking, frame,
  coordinate, relocalize, features.
- The scan's own methods in result.json never change; the fix is one more method named "Fixed".
- Eli's rooms are a test set: fixes never tune anything.

## Review Focus

1. A drag that would push a wall through the one across from it (room width below 0.3 m): the wall stops at 0.3 m.
2. A locked neighbour: moving a wall that would change a locked length is refused, the wall doesn't move.
3. Removing the last step of a four-wall room: refused, the room keeps at least four walls.
4. An opening whose wall is split or merged stays on the same stretch of wall (re-anchored by its middle).
5. A scan whose fit failed (no walls): Edit Room is not offered.

---

### Task 1: The plan model and its wall edits

**Files:**
- Create: `IndoorAirMapper/RoomScanning/RGBPlanEdit.swift`
- Test: `/Users/eli/Downloads/roomMapper-tools/nolidar-test/swiftcheck/planedit/main.swift` (harness, outside the repo)

**Interfaces:**
- Produces:
  - `struct RGBPlan: Codable, Equatable, Sendable` with `var corners: [SIMD2<Double>]` (wall i runs from corner i
    to corner i+1, wrapping), `var axes: [Int]` (0: wall runs along y, so it moves in x; 1: runs along x),
    `var locked: Set<Int>`, `var pieces: [Piece]`, `var gaps: [Gap]`, `var height: Double`, `var floor: Double`.
  - `func length(_ i: Int) -> Double`, `var area: Double` (shoelace).
  - `mutating func moveWall(_ i: Int, by d: Double) -> Bool`
  - `mutating func moveCorner(_ k: Int, to p: SIMD2<Double>) -> Bool`
  - `mutating func setLength(_ i: Int, _ L: Double) -> Bool` (moves wall i+1, or wall i-1 when i+1 can't move;
    then locks i)
  - `mutating func splitWall(_ i: Int, at p: SIMD2<Double>) -> Int?` (returns the new middle wall's index)
  - `mutating func removeStep(_ i: Int) -> Bool`
  - `func align(_ i: Int, offset d: Double) -> (d: Double, guide: Int?)` (snaps to a parallel wall)

- [ ] **Step 1: Write the failing harness checks** in planedit/main.swift, on a 4 by 3 m room
  (corners (0,0),(4,0),(4,3),(0,3), axes [1,0,1,0]):
  - `moveWall(1, by: 0.5)` gives corners (4.5,0),(4.5,3); area 13.5; lengths of walls 0 and 2 are 4.5.
  - `moveWall(1, by: -3.9)` returns true but stops the wall at x 0.3 (Review Focus 1).
  - with `locked = [0]`, `moveWall(1, by: 0.5)` returns false and corners are unchanged (Review Focus 2).
  - `moveCorner(2, to: (5, 4))`: walls 1 and 2 move; corners (5,0),(5,4),(0,4).
  - `setLength(0, 3.2)`: corner 1 is at x 3.2, wall 0 is locked.
  - `splitWall(0, at: (2, 0))` returns the middle wall index; the outline gets 8 corners; then
    `moveWall(mid, by: -0.4)` makes a 0.4 m recess and the area grows by 0.4 times the middle wall's length.
  - `removeStep(mid)` restores 4 corners and area 12; `removeStep` on a plain four-wall room returns false
    (Review Focus 3).
  - `align(1, offset: 0.07)` on a room with another wall at x 4.08 returns d 0.08 and that wall's index.

- [ ] **Step 2: Compile the harness and see it fail** (no RGBPlan yet):
  `xcrun swiftc -O -D DEBUG IndoorAirMapper/RoomScanning/RGBPlanEdit.swift <harness>/main.swift -o <harness>/planedit`
  through `buildq run --lock --here --light`. Expected: does not compile.

- [ ] **Step 3: Implement RGBPlan's walls.** `moveWall` moves corners i and i+1 along the wall's normal axis;
  the neighbours stretch. Refuse when a locked neighbour's length would change; clamp so no wall across the room
  comes nearer than 0.3 m. `splitWall` inserts corners [P1, P1, P2, P2] at P minus and plus 0.5 m along the wall
  (clamped inside it), giving two zero-length connectors around the middle piece. `removeStep` moves wall i onto
  the line of wall i-2, then drops zero-length walls and merges neighbours on the same axis, refusing below four
  walls.

- [ ] **Step 4: Run the harness:** expected output `planedit: all checks passed`.

- [ ] **Step 5: Commit** `feat: camera-only room plan model with wall, corner, length and step edits`.

### Task 2: Furniture, openings, snapping, and the round trip to a result method

**Files:**
- Modify: `IndoorAirMapper/RoomScanning/RGBPlanEdit.swift`
- Modify: `IndoorAirMapper/RoomScanning/RGBFurniture.swift:14-19` (add `var turn: Double?` to `Box`, radians in
  the room frame, nil meaning square to the room)
- Test: the same harness

**Interfaces:**
- Consumes: Task 1's `RGBPlan`.
- Produces:
  - `struct Piece: Codable, Equatable, Sendable { var kind: String; var centre: SIMD2<Double>; var width: Double;
    var depth: Double; var bottom: Double; var top: Double; var turn: Double }`
  - `struct Gap: Codable, Equatable, Sendable { var kind: String; var wall: Int; var along: Double; var width:
    Double; var bottom: Double; var top: Double }` (along: metres from the wall's first corner to the middle)
  - `mutating func movePiece(_ k: Int, to c: SIMD2<Double>)`, `mutating func resizePiece(_ k: Int, width: Double,
    depth: Double)`, `mutating func turnPiece(_ k: Int, to a: Double)` (snaps per Global Constraints),
    `mutating func setKind(_ k: Int, _ kind: String)` (size and place unchanged)
  - `mutating func slideGap(_ k: Int, along: Double)`, `mutating func setGapWidth(_ k: Int, _ w: Double)`
    (clamped inside the wall), `mutating func addGap(kind: String, wall: Int, near p: SIMD2<Double>)`
  - `static func snap(_ v: Double, fast: Bool) -> Double` (0.05 fast, 0.01 slow)
  - `init?(method: RGBScanResult.Method)` (nil when the fit has no walls: Review Focus 5) and
    `func method(from base: RGBScanResult.Method) -> RGBScanResult.Method` named "Fixed": walls with seen 1,
    area and length from the plan, heightFromDepth = height, boxes with turn, openings from gaps.

- [ ] **Step 1: Add the failing checks:**
  - `turnPiece(0, to: .pi / 2 + 0.05)` gives turn exactly .pi / 2.
  - `setKind(0, "sofa")` keeps centre, width and depth.
  - a gap on wall 0 at along 1.0 width 0.9; `slideGap(0, along: 3.9)` clamps to 3.55 (inside a 4 m wall).
  - after `splitWall(0, at: (3, 0))` the gap is still on the wall that holds its middle, at the same place in the
    room (Review Focus 4).
  - round trip: `RGBPlan(method: m)!.method(from: m)` has the same walls, area within 0.01 m², the same furniture
    boxes and openings; `RGBPlan(method:)` on a failed fit is nil.

- [ ] **Step 2: Compile and see them fail.**

- [ ] **Step 3: Implement** the pieces, gaps, snap and the round trip. After any wall edit that changes the
  outline, gaps are re-anchored: each to the wall nearest its middle on the same axis, keeping its place.

- [ ] **Step 4: Run the harness:** `planedit: all checks passed`.

- [ ] **Step 5: Commit** `feat: camera-only room plan furniture, doors and windows, snapping and saving as Fixed`.

### Task 3: The editor screen

**Files:**
- Create: `IndoorAirMapper/RoomScanning/LocalRGBPlanEditor.swift`

**Interfaces:**
- Consumes: Tasks 1 and 2.
- Produces: `struct LocalRGBPlanEditor: View { init(plan: RGBPlan, scanPlan: RGBPlan, done: (RGBPlan?) -> Void) }`
  (nil means Cancel).

- [ ] **Step 1: Build the screen** per the spec's Design section:
  - a Canvas of the plan: walls with lengths (a lock beside locked ones), corners, furniture as outlined boxes
    with their kind, doors as a gap with a swing arc, windows as a double line; the selection in blue with handles;
    guide lines while a drag is lined up; zoom and pan with two fingers (MagnifyGesture plus DragGesture with two
    touches via a UIKit pan recognizer);
  - one-finger drag on an item edits it; a tap selects the nearest item within 22 points;
  - the bottom panel: for a wall, its length (tap for Set Length), Split Wall, Remove Step on a step; for
    furniture, width, depth and height, the Kind menu, Delete; for an opening, Door or Window, width (and a window's height off the floor), Delete;
    for nothing selected, the ceiling height (tap for Set Height);
  - dragging a wall with a locked length asks Unlock Length? first (magicplan's way), then unlocks it;
  - Set Length and Set Height: a sheet with a number field in metres and Apply;
  - the bottom bar: Undo, Redo, Add (Furniture, Door, Window; a door or window then asks to tap a wall), Done; a
    top bar Cancel and Reset to Scan;
  - UISelectionFeedbackGenerator tick on each snap; undo via the environment's UndoManager registering whole
    plan snapshots, so the three finger swipe and shake work too.

- [ ] **Step 2: App compile** through buildq (the phone build command from the session notes, `build` only).
  Expected: BUILD SUCCEEDED.

- [ ] **Step 3: Commit** `feat: camera-only room editor on the floor plan`.

### Task 4: Wiring, the 3D view, and on the phone

**Files:**
- Modify: `IndoorAirMapper/RoomScanning/LocalRGBScanPrototype.swift` (ResultView's Floor Plan section, the
  result.json save, Room3DView)

- [ ] **Step 1:** ResultView: an Edit Room button under the floor plan when `RGBPlan(method:)` is not nil; it
  opens the editor full screen starting from the Fixed method's plan when there is one, else the shown method's;
  Done replaces or adds the "Fixed" method, selects it and writes result.json beside the scan as today.

- [ ] **Step 2:** Room3DView and FloorPlan draw a box with `turn` turned about its centre.

- [ ] **Step 3:** Phone build, install, and a walk: open the last scan, fix a wall, a length, a step, a piece and a
  door; Done; the 3D view and Measured values follow; reopen the scan and the fix is still there.

- [ ] **Step 4: Commit** `feat: camera-only result opens the room editor and keeps the fixed room`.
