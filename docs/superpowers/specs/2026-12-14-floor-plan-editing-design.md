# Fixing the camera-only room on its floor plan

Test app only (the camera-only scan on the iPhone, DEBUG builds). 2026-12-14.

## Why

The camera-only scan gets rooms close but not right: walls 40 to 50 cm off at the corners, a missed recess, a
piece of furniture the wrong size or kind, a door it didn't see. Eli wants to fix the result on the phone, easily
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
- Editing in the camera view or the 3D view (Eli chose the floor plan, 2026-12-14).
- More than one room or more than one floor.

## Anti-goals

- Fixes never tune the detectors or thresholds: Eli's rooms are a test set only. They may be used to measure how
  far off the scan was.
- No hidden modes: a person never has to know they are "in" a mode to understand what a touch will do.

## Approaches (Eli picked 1)

1. **On the floor plan.** Drag walls, corners, boxes and openings on the top view; the 3D view follows. Precise,
   works with a finger, no camera needed.
2. In the camera view: drag the lines drawn in the room. Natural, but small lines are fiddly and the camera must
   be on.
3. In the 3D view: the most visual, but the gestures fight with turning and zooming.

## The design

**Where.** The result screen's Floor Plan section gets an Edit Room button. It opens a full-screen editor: the plan
large in the middle, a small bar at the bottom (Undo, Redo, Add, Done), and a strip above it that shows the
selected thing's values (a wall's length, a box's width, depth and height, an opening's width) with steppers.

**Touches.**

| Touch | Does |
|---|---|
| One finger on empty floor | nothing selected; drag pans the plan |
| Two fingers | pinch zooms, drag pans |
| Tap a wall, corner, box or opening | selects it (the nearest within 22 points, so thin lines are easy to hit) |
| Drag a wall | moves it straight in or out; the two walls beside it stretch, so corners stay closed and square |
| Drag a corner | moves both walls that meet there |
| Drag a box | moves it; drag one of its corner handles to resize; the turn handle turns it a quarter turn |
| Drag an opening | slides it along its wall; its end handles change its width |
| Double tap a wall | adds a step there: the wall splits and the middle piece can be dragged out (a recess or a bay) |

The selected thing's strip also has Delete (a wall: only a step can be removed, which flattens it), the kind menu
for a box (RoomPlan's kinds: storage, table, bed, chair, sofa, toilet, sink, refrigerator, oven, television,
stairs, other) and for an opening (door, window). Add offers Furniture, Door and Window: furniture appears in the
middle of the view, ready to drag; a door or window then goes on the wall you tap.

**Snapping.** Positions snap to 5 cm, and a wall snaps to line up with any other parallel wall within 10 cm; a box
edge snaps to a wall's face within 10 cm. A light haptic tap marks each snap. Lengths in metres show beside the
dragged wall while the finger is down, and every wall's length shows as it does today.

**Saved.** Done saves the fixed room as a method called "Fixed" in the scan's result.json, with its area,
lengths and height worked out again, and makes it the one shown. The scan's own methods stay as they were;
Reset to Scan in the editor starts again from the scan.

**Where the code goes.** The rules (moving a wall and stretching its neighbours, steps, snapping, keeping openings
on their walls, the area) go in a new RoomScanning/RGBPlanEdit.swift with no SwiftUI, checked by a harness test
like the other camera-only files. The editor view goes in its own file, LocalRGBPlanEditor.swift.

## Left to the builder

The exact colours, handle sizes (at least 44 points to touch), the strip's layout, and how long Undo history is.
