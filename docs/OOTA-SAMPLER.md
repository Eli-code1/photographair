# The OOTA air sampler

The OOTA is an air sampler designed by Ari Machtinger. Since task 105 it is a preset in the sampler
type picker, beside AerosolSense, Apollo and Other, and the app draws a simplified model of it. Its
size is provisional, and the app doesn't yet know where its air intake is or how it stands. This page
says what the app does with it now, where the numbers came from, and what still needs an answer.

## What the app does now

| Where | What happens |
|---|---|
| Type picker (placing a sampler, editing one, the Air Sampler and Suggest a Spot buttons) | OOTA is a fourth choice. It is saved as the text `OOTA` in `samplerType`, like the other presets. AerosolSense stays the default. |
| A sampler saved under Other with "OOTA" typed in | Builds before task 105 had no OOTA preset, so the typed text was kept as typed (trimmed): "OOTA", "Oota" or "oota". All of them reopen as OOTA, because the picker reads stored types as the drawing does (any case, spaces around it ignored). "OOTA" stays as it is. Any other spelling stays as typed until the sampler's fields are edited and saved; that save stores "OOTA", so samplers.csv and the lab's row change then. |
| Settings > Diagnostics > Sampler Model Preview (DEBUG builds) | The OOTA model, from every side, with its size marked provisional. |
| Review in 3D and the live camera | The OOTA model instead of the plain marker. |
| Export 3D Models With Samplers and Vents | The OOTA model, with `modelIs` "illustration, size provisional, shapes simplified, intake not confirmed". |
| The lab's term map (`OntologyTerms.json`) | `OOTA` is listed under `samplerModel` with no term (`null`): the lab's ontology has no OOTA yet. |

### Where it is: the guessed middle of the round opening

Until Ari confirms which opening takes in room air and how the OOTA is supported, the app uses one
provisional point for it: the middle of the large round opening on the front face, 63 mm above the
base (half way up the 126 mm body) and 142 mm in front of the back. It is the same point in the drawn
model (`intakePoint` in `SamplerCatalog+OOTA.swift`) and in placing (`SamplerMount.body`), so:

- Aimed at in the live camera: the stored position is the aimed point, and the model is drawn with its
  opening there. An aim at the opening of an OOTA on a table stands it on the table.
- Tapped on a table or the floor in Review in 3D: the opening is stored 63 mm above the surface.
- Tapped on a wall: the opening is stored 142 mm out from the wall, so its back is on the wall.
- The Intake height row and the list show the opening's height.

This point is a guess, not a measured intake, and no part of the model is marked as the intake. When the
answers come, change it in those two places (see the table below).

### What stays generic

- Aiming in the live camera: the generic hint, "Aim at the sampler's air intake."
- Which way it faces: no facing is suggested (`PlacementFacing`, the same answer as Other).
- Suggest a Spot: no size entry (`SamplerDimensions`), so the generic footprint is used, and it may go on a
  stand, like any type that isn't known to have no mount for one.

## The provisional model

From the notes another assistant made on the Onshape workspace "OOTA V1.1" (the Onshape documents need
a sign-in; nobody has measured an assembled unit). Every number is in
`Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/SamplerCatalog+OOTA.swift`.

| Part | As drawn | Source |
|---|---|---|
| Back shell | 126 by 126 mm, 104 mm deep | CAD reference edges: two rim edges of 126 mm, a vertical edge of 104 mm |
| Front shell | 38 mm deep, the same 126 by 126 mm face | 38 mm is a CAD reference edge; the face size is assumed |
| Assembled body | 126 by 126 by 142 mm | the two shells, no overlap at the slide joint assumed |
| Round opening on the front | about 72 mm across, centered, the face dishing in to it | a guess from the description |
| Twist retainer cutouts | three dark notches on the edge of the opening, a third of a turn apart | a guess at their number and place |
| Filter holder and filter | a grey disc with a light filter, just behind the opening | a guess |
| Smaller round hole | 10 mm across, off center on the right narrow side of the front shell | which side and its size are guesses |
| Mesh panel on the back | a dark 100 mm square with a grid of light wires | its size is a guess; the real panel is recessed inside the rim |
| Colors | light warm grey shell, grey seam line | chosen to match the other samplers; the real colors are not known |

The broad face with the round opening is drawn as the front (+Z), and the sampler stands on one of its
narrow sides. Both are choices for the drawing only. No OOTA lettering is drawn (the models carry no
lettering or logo). The 3D export draws the body as a solid block, as it does for every sampler, so
there the round opening shows only as its three notches.

## Open questions for Ari

Fill these in as data; each answer changes one place in the code, named in the last column.

| Question | Answer | What it changes |
|---|---|---|
| Assembled size (width, height, depth), with the overlap at the slide joint | not known | `ootaProvisionalSize` in `SamplerCatalog+OOTA.swift`; then a `SamplerDimensions` entry |
| Which opening takes in room air: the large round twist retainer opening, the mesh, or the smaller round hole | not known (the round opening is the likely one) | the part marked `isIntake` and `intakePoint` in `SamplerCatalog+OOTA.swift` |
| Which way that opening faces when installed (toward the room, up, down) | not known | which face is the model's front; a facing rule in `PlacementFacing` |
| What supports it in service (a table, a tripod, a wall, hung from something), and whether it can go on a stand | not known | `SamplerMount.body` and `PlacementGuidance.samplerTypesWithoutStand` |
| Where the intake center is relative to that support (height above the base, distance from the back) | not known | `SamplerMount.body` and `SamplerDimensions` (intake height above the base) |
| What the mesh and the smaller round hole are for | not known | the drawing only |
| The real colors and the size and place of the opening, cutouts, hole and mesh | not known | the drawing only |
| Whether the lab's ontology should get an OOTA term | not known | `Tools/ontology-terms.py` and `OntologyTerms.json` |

Once the intake and the support are confirmed, set `measurementsAreProvisional` to false, give the
model its intake part and the confirmed point, change the OOTA's numbers in `SamplerMount.body` to match,
and add it to `SamplerDimensions` and, if it has a rule, `PlacementFacing`, each with a test.
