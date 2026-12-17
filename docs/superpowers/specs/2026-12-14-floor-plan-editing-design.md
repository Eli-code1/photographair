# Fixing the camera-only room on its floor plan

Test app only (the camera-only scan on the iPhone, DEBUG builds). 2026-12-14.

## Why

The camera-only scan gets rooms close but not right: walls 40 to 50 cm off at the corners, a missed recess, a
piece of furniture the wrong size or kind, a door it didn't see. The owner wants to fix the result on the phone, easily
and smoothly, instead of scanning again. A fixed room is what the rest of the app would use (sampler placement,
airflow), and the fixes show where the scan goes wrong.

## Goals

- Everything on the result can be fixed on the floor plan with one finger: walls, corners, a missing step in the
  outline, furniture (place, size, turn, kind, add, remove), doors and windows (place, width, kind, add, remove),
  and the ceiling height.
- It feels like a drawing app: things move under the finger, lengths read out while dragging, values snap to
  5 cm and to the room's other walls with a light tap of the haptics, every change can be undone.
- The 3D view and the measured values follow the fixed room.
- The scan's own result is kept beside the fixed one.

## Non-goals

- Walls at any angle: the scan's rooms are square-cornered (every wall along one of the room's two directions),
  so the editor keeps them square. A slanted wall is a later step if a real room needs it.
- Editing in the camera view or the 3D view (the owner chose the floor plan, 2026-12-14).
- More than one room or more than one floor.

## Anti-goals

- Fixes never tune the detectors or thresholds: the owner's rooms are a test set only. They may be used to measure how
  far off the scan was.
- No hidden modes: a person never has to know they are "in" a mode to understand what a touch will do.

## Approaches (the owner picked 1)

1. **On the floor plan.** Drag walls, corners, boxes and openings on the top view; the 3D view follows. Precise,
   works with a finger, no camera needed.
2. In the camera view: drag the lines drawn in the room. Natural, but small lines are fiddly and the camera must
   be on.
3. In the 3D view: the most visual, but the gestures fight with turning and zooming.

## How other apps do it (2026-12-14), and what we take

| App | What it does | We take |
|---|---|---|
| Polycam floor plan editor | Select a wall, door, window or object; a properties panel shows its sizes, Delete and Replace. Drag a wall or its end. Doors and windows slide along their wall and resize. Add a door or window: pick it, then tap the wall it goes in. Replacing a piece keeps its scanned size. Undo and Redo. Edits show in the 3D plan at once. | the panel, drag, slide along the wall, pick then tap a wall, replace keeps size, Undo and Redo, 3D follows |
| magicplan | Tap a wall, then tap its blue length to type or scroll the exact measurement. A measurement you set is locked (a small lock) so later edits don't change it; dragging it again unlocks it. Tap a corner to get a drag arrow; the walls that meet there follow. | tap the length to set it exactly, the lock, corner drag |
| Apple Freeform | Tapping a shape shows blue handles; guide lines appear while dragging when an edge or centre lines up with another. | blue handles, guide lines while dragging |
| iOS | Three finger swipe or shake to undo; a light haptic tick on snapping. | both |

## The design

**Where.** The result screen's Floor Plan section gets an Edit Room button. It opens a full-screen editor: the plan
large in the middle and a bar at the bottom (Undo, Redo, Add, Done). Selecting something slides up a small panel
from the bottom with its values, Delete, and its other choices, as in Polycam and magicplan.

**Touches.**

| Touch | Does |
|---|---|
| One finger on empty floor | clears the selection; drag pans the plan |
| Two fingers | pinch zooms, drag pans |
| Tap a wall, corner, piece of furniture or opening | selects it (the nearest within 22 points, so thin lines are easy to hit) and shows blue handles |
| Drag a wall | moves it straight in or out; the two walls beside it stretch, so corners stay closed and square |
| Drag a corner | moves both walls that meet there |
| Tap a length (a wall's, or a size in the panel) | opens Set Length: a number to type or scroll to, in metres and centimetres, then Apply. The length is then locked (a small lock beside it) so moving other walls never changes it; dragging that wall unlocks it after a question |
| Drag furniture | moves it; a corner handle resizes it; the turn handle turns it, snapping at every quarter turn and to the nearest wall's direction |
| Drag an opening | slides it along its wall; its end handles change its width |
| Split Wall (in a wall's panel) | splits the wall where you tapped it, with a step to drag out: a recess or a bay. A step's panel has Remove Step, which flattens it |

The panel for furniture has a Kind menu (RoomPlan's kinds: storage, table, bed, chair, sofa, toilet, sink,
refrigerator, oven, television, stairs, other); changing the kind keeps its size and place. An opening's panel
switches between Door and Window and has its width, and for a window its height off the floor. Add offers
Furniture, Door and Window: furniture appears in the middle of the view, ready to drag; a door or window then
goes on the wall you tap. The ceiling height is a value row with Set Height in the panel when nothing is
selected.

**Snapping.** Positions snap to 1 cm while dragging slowly and 5 cm when fast, a wall snaps to line up with any
other parallel wall within 10 cm, and a box edge snaps to a wall's face within 10 cm. A thin guide line shows
what it lined up with, and a light haptic tick marks each snap. Lengths in metres show beside the
dragged wall while the finger is down, and every wall's length shows as it does today.

**Undo.** Undo and Redo buttons, plus the iPhone's own three finger swipe and shake.

**Saved.** Done saves the fixed room as a method called "Fixed" in the scan's result.json, with its area,
lengths and height worked out again, and makes it the one shown. The scan's own methods stay as they were;
Reset to Scan in the editor starts again from the scan.

**Where the code goes.** The rules (moving a wall and stretching its neighbours, steps, snapping, keeping openings
on their walls, the area) go in a new RoomScanning/RGBPlanEdit.swift with no SwiftUI, checked by a harness test
like the other camera-only files. The editor view goes in its own file, LocalRGBPlanEditor.swift.

## Left to the builder

The exact colours, handle sizes (at least 44 points to touch), the strip's layout, and how long Undo history is.
