# The OOTA air sampler

The OOTA is an air sampler designed by Ari Machtinger. Since task 105 it is a preset in the sampler
type picker, beside AerosolSense, Apollo and Other, and the app draws a simplified model of it. The air
goes in through the filter in its round opening (Ari's research day poster). Its size and how it stands
are still provisional. This page says what the app does with it now, where the numbers came from, and
what still needs an answer.

## What the app does now

| Where | What happens |
|---|---|
| Type picker (placing a sampler, editing one, the Air Sampler and Suggest a Spot buttons) | OOTA is a fourth choice. It is saved as the text `OOTA` in `samplerType`, like the other presets. AerosolSense stays the default. |
| A sampler saved under Other with "OOTA" typed in | Builds before task 105 had no OOTA preset, so the typed text was kept as typed (trimmed): "OOTA", "Oota" or "oota". All of them reopen as OOTA, because the picker reads stored types as the drawing does (any case, spaces around it ignored). "OOTA" stays as it is. Any other spelling stays as typed until the sampler's fields are edited and saved; that save stores "OOTA", so samplers.csv and the lab's row change then. |
| Settings > Diagnostics > Sampler Model Preview (DEBUG builds) | The OOTA model, from every side, with its size marked provisional. |
| Review in 3D and the live camera | The OOTA model instead of the plain marker. |
| Export 3D Models With Samplers and Vents | The OOTA model, with `modelIs` "illustration, size provisional, shapes simplified". |
| The lab's term map (`OntologyTerms.json`) | `OOTA` is listed under `samplerModel` with no term (`null`): the lab's ontology has no OOTA yet. |

### Where it is: the middle of the filter

The air goes in through the filter inside the blue twist ring (the poster), so the filter is the
model's intake part. Where it sits follows the provisional size: the middle of the front face, 63 mm
above the base (half way up the 126 mm body) and 142 mm in front of the back. It is the same point in
the drawn model (`intakePoint` in `SamplerCatalog+OOTA.swift`) and in placing (`SamplerMount.body`), so:

- Aimed at in the live camera: the stored position is the aimed point, and the model is drawn with its
  filter there. An aim at the filter of an OOTA on a table stands it on the table.
- Tapped on a table or the floor in Review in 3D: the filter is stored 63 mm above the surface.
- Tapped on a wall: the filter is stored 142 mm out from the wall, so its back is on the wall. The
  poster shows one hung high on a door, so this is a real way it is used.
- The Intake height row and the list show the filter's height.

Once the assembled unit is measured, change the point in those two places (see the table below).

### What stays generic

- Aiming in the live camera: the generic hint, "Aim at the sampler's air intake."
- Which way it faces: no facing is suggested (`PlacementFacing`, the same answer as Other).
- Suggest a Spot: no size entry (`SamplerDimensions`), so the generic footprint is used, and it may go on a
  stand, like any type that isn't known to have no mount for one.

## The provisional model

From the notes another assistant made on the Onshape workspace "OOTA V1.1" (the Onshape documents need
a sign-in), a photo of the lab's first OOTA test and Ari's research day poster (both in the lab's Slack;
not copied into the repository). Nobody has measured an assembled unit. Every number is in
`Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Presentation/SamplerCatalog+OOTA.swift`.

| Part | As drawn | Source |
|---|---|---|
| Back shell | 126 by 126 mm, 104 mm deep, white | CAD reference edges (two rim edges of 126 mm, a vertical edge of 104 mm); the color from the photo |
| Front shell | 38 mm deep, the same 126 by 126 mm face, navy blue | 38 mm is a CAD reference edge; the face size is assumed; the color from the photo (red ones exist too) |
| Assembled body | 126 by 126 by 142 mm | the two shells, no overlap at the slide joint assumed. It looks thinner in photos, maybe 6 to 8 cm front to back; not measured |
| Twist ring | a bright blue ring 68 mm across in the middle of the front face, with three tabs a third of a turn apart | the photo; its size is a guess |
| Filter (the intake) | a light grey disc 39.5 mm across inside the ring | the poster: spunbond polypropylene, 39.5 mm exposed diameter (flow 100 liters per minute, 40 dB) |
| Smaller round hole | 10 mm across, off center on the right narrow side of the front shell | the photo shows the power cable coming out of the right side; its size is a guess |
| Mesh panel on the back | a dark 100 mm square with a grid of light wires | its size is a guess; the real panel is recessed inside the rim |

It stands upright on one narrow edge with the opening facing the room (the photo), which is how the model
is drawn: the face with the ring is the front (+Z). The photo shows "OOTA" in light grey letters at the
top right of the front; they are left out, because the models carry no lettering or logo. The 3D export
draws the shells as solid blocks, as it does for every sampler; the ring, its tabs and the filter stand a
millimeter or so proud of the face, so they show there too.

## Open questions for Ari

Fill these in as data; each answer changes one place in the code, named in the last column.

| Question | Answer | What it changes |
|---|---|---|
| Which opening takes in room air | The round opening, through the filter in the twist ring (Ari's poster, 2026-11-25) | done: the filter is the intake part |
| Which way that opening faces when installed | Toward the room, standing on a table or hung on a wall or a door (the photo and the poster) | done: drawn as the front; Review in 3D draws a wall-hung one with its back on the wall |
| Assembled size (width, height, depth), with the overlap at the slide joint | not measured; looks thinner in photos (about 6 to 8 cm deep) | `ootaProvisionalSize` in `SamplerCatalog+OOTA.swift`; then a `SamplerDimensions` entry |
| Where the filter's middle is relative to the base and the back | not measured; drawn in the middle of the front face | `intakePoint` in `SamplerCatalog+OOTA.swift` and `SamplerMount.body` |
| What it stands on in service, and whether it can go on a tripod | a table or a wall seen so far; a tripod not known | `SamplerMount.body` and `PlacementGuidance.samplerTypesWithoutStand` |
| Which way it should face for sampling (a rule like the Apollo's) | not known | a facing rule in `PlacementFacing` |
| What the mesh on the back is for | not known | the drawing only |
| The size of the ring, the side hole and the mesh | not known | the drawing only |
| Whether the lab's ontology should get an OOTA term | not known | `Tools/ontology-terms.py` and `OntologyTerms.json` |

Once the size and the support are confirmed, set `measurementsAreProvisional` to false, move the intake
point to the measured place, change the OOTA's numbers in `SamplerMount.body` to match, and add it to
`SamplerDimensions` and, if it has a rule, `PlacementFacing`, each with a test.
