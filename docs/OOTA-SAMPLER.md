# The OOTA air sampler

The OOTA is an air sampler designed by a member of the lab. Since task 105 it is a preset in the sampler
type picker, beside AerosolSense, Apollo and Other, and the app draws a simplified model of it. The air
goes in through the filter in its round opening. Its size is estimated, not measured, and the design
may keep changing, so the model is provisional. This page says what the app does with it, where the
numbers came from, and what still needs an answer.

**Provisional in the code only.** The owner (2026-11-25): "Mark it as provisional in the code but the
user should see it as a normal thing." `measurementsAreProvisional` is true for the OOTA, and the code
comments and this page say what is estimated. No screen, the Sampler Model Preview, and the 3D export
show or say it: there the OOTA looks and reads exactly like the Apollo and the AerosolSense.

## References

| Source | Date | Use |
|---|---|---|
| the designer's research day poster (kept by the lab) | 2026-10-22 | **The reference**, the newest found. Where the sources differ, the poster wins. |
| The first-test photo (shared in the lab) | 2026-06-30 | An older version: colors, how it stands. Its power cable came out of the right side; the poster has the jack on the front. |
| The Onshape workspace "OOTA V1.1" | | Seen only by another assistant (another assistant's notes), not by us; its documents need a sign-in. The 126 mm rim and the 38 mm front shell edges come from those notes. |

Nothing is copied from the poster or the photo into the repository. A "OOTA 2.0" mentioned in the lab was a
joke about a two-filter Apollo, not a new version.

## What the app does now

| Where | What happens |
|---|---|
| Type picker (placing a sampler, editing one, the Air Sampler and Suggest a Spot buttons) | OOTA is a fourth choice. It is saved as the text `OOTA` in `samplerType`, like the other presets. AerosolSense stays the default. |
| A sampler saved under Other with "OOTA" typed in | Builds before task 105 had no OOTA preset, so the typed text was kept as typed (trimmed): "OOTA", "Oota" or "oota". All of them reopen as OOTA, because the picker reads stored types as the drawing does (any case, spaces around it ignored). "OOTA" stays as it is. Any other spelling stays as typed until the sampler's fields are edited and saved; that save stores "OOTA", so samplers.csv and the lab's row change then. |
| Settings > Diagnostics > Sampler Model Preview (DEBUG builds) | The OOTA model from every side, with its size line like the others'. |
| Review in 3D and the live camera | The OOTA model instead of the plain marker. |
| Export 3D Models With Samplers and Vents | The OOTA model, with the same `modelIs` as the other samplers. |
| The lab's term map (`OntologyTerms.json`) | `OOTA` is listed under `samplerModel` with no term (`null`): the lab's ontology has no OOTA yet. |

### Where it is: the middle of the filter

The air goes in through the filter inside the twist ring (the poster), so the filter is the model's
intake part. It sits in about the middle of the front face: 63 mm above the base (half way up the
126 mm body) and 70 mm in front of the back (the whole estimated depth). It is the same point in the
drawn model (`intakePoint` in `SamplerCatalog+OOTA.swift`) and in placing (`SamplerMount.body`), so:

- Aimed at in the live camera: the stored position is the aimed point, and the model is drawn with its
  filter there. An aim at the filter of an OOTA on a table stands it on the table.
- Tapped on a table or the floor in Review in 3D: the filter is stored 63 mm above the surface.
- Tapped on a wall: the filter is stored 70 mm out from the wall, so its back is on the wall. The poster
  shows one on a bracket at the top of a door frame, opening facing the room; the wall rule covers that.
- The Intake height row and the list show the filter's height.

Once a unit is measured, change the point in those two places (see the table below).

Aiming in the live camera (task 147): Sampler asks which sampler first, and the OOTA's hint names its intake,
"Aim at the filter in the round opening on the front. That's the air intake." Aimed at the filter, its drawing faces
the iPad the way the filter does (`SamplerAimPose`).

### What stays generic

- Which way it faces: no facing is suggested (`PlacementFacing`, the same answer as Other).
- Suggest a Spot: no size entry (`SamplerDimensions`), so the generic footprint is used, and it may go on a
  stand, like any type that isn't known to have no mount for one.

## The provisional model

Every number is in
`Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/SamplerCatalog+OOTA.swift`.

| Part | As drawn | Source |
|---|---|---|
| Body | 126 by 126 mm, 70 mm deep | width and height from the CAD rim edges; **depth estimated from photos, not measured; confirm with the designer** (about 55 percent of the width in the side views; the earlier 142 mm added both shells' CAD edges with no overlap) |
| Front shell | the front 38 mm, navy blue | 38 mm is a CAD edge; the color from the photo and the poster (red bodies exist too) |
| Back half | white, with a dark 100 mm square mesh panel and a grid of light wires on its back | the color from the photo; the panel's size is a guess (the real one is recessed inside the rim) |
| Twist ring | bright blue, 68 mm across, in about the middle of the front face, with three tabs a third of a turn apart | the photo and the poster; its size is a guess. The door-frame unit has a cream ring. |
| Drip tab | a small drop shaped tab at the bottom of the ring, in the ring's color | the poster; its size is a guess |
| Filter (the intake) | a light grey disc 39.5 mm across inside the ring | the poster: spunbond polypropylene, 39.5 mm exposed diameter (flow 100 liters per minute, 40 dB) |
| Power jack | a small black round connector, 9 mm across, low on the right of the front face | the poster; its size and exact place are guesses |

It stands upright on one narrow edge with the opening facing the room, which is how the model is drawn:
the face with the ring is the front (+Z). The poster shows "OOTA" in light grey letters at the top right
of the front (turned sideways on the door-frame unit); they are left out, because the models carry no
lettering or logo. The 3D export draws the shells as solid blocks, as it does for every sampler; the ring,
its tabs, the filter and the jack stand a millimeter or so proud of the face, so they show there too.

## Open questions for the designer

Fill these in as data; each answer changes one place in the code, named in the last column.

| Question | Answer | What it changes |
|---|---|---|
| Which opening takes in room air | The round opening, through the filter in the twist ring (the poster) | done: the filter is the intake part |
| Which way that opening faces when installed | Toward the room, standing on a table or on a bracket at the top of a door frame (the photo and the poster) | done: drawn as the front; Review in 3D draws a wall-hung one with its back on the wall |
| Assembled size, above all the depth | not measured; depth estimated from photos (about 70 mm); confirm with the designer | `ootaProvisionalSize` in `SamplerCatalog+OOTA.swift`; then a `SamplerDimensions` entry |
| Where the filter's middle is relative to the base and the back | not measured; drawn in the middle of the front face | `intakePoint` in `SamplerCatalog+OOTA.swift` and `SamplerMount.body` |
| What it stands on in service, and whether it can go on a tripod | a table or a door-frame bracket seen so far; a tripod not known | `SamplerMount.body` and `PlacementGuidance.samplerTypesWithoutStand` |
| Which way it should face for sampling (a rule like the Apollo's) | not known | a facing rule in `PlacementFacing` |
| What the mesh on the back is for | not known | the drawing only |
| The sizes of the ring, the tabs, the jack and the mesh; whether the design changes again | not known | the drawing only |
| Whether the lab's ontology should get an OOTA term | not known | `Tools/ontology-terms.py` and `OntologyTerms.json` |

Once the size and the support are confirmed, set `measurementsAreProvisional` to false, move the intake
point to the measured place, change the OOTA's numbers in `SamplerMount.body` to match, and add it to
`SamplerDimensions` and, if it has a rule, `PlacementFacing`, each with a test.
