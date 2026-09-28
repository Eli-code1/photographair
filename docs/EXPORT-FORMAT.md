# Export format

This describes exactly what is in a ZIP file produced by Indoor Air Mapper's Export Project button, taken directly from the export code in `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Export/`. If you are reading this to write a script that processes an export, this file plus the exported `README.txt` should be everything you need.

## Coordinate system

Every position in an export is stated in the ARKit world coordinate system established during that room's own capture session, in meters, right-handed, with +Y pointing up. This is spec §147's coordinate statement, and it appears verbatim at the top of every export's `README.txt`:

```
Positions are represented in the ARKit world
coordinate system established during the room
capture session.

Units are meters.
```

Two important consequences:

- **Each room has its own coordinate frame.** Positions in one room are not related to positions in another room, even in the same project. There is no shared "building" coordinate system.
- **The origin is wherever the iPad was when that room's scan started.** It is not a corner of the room, and it is not any fixed real-world reference point.

Every stored position also comes with its full 4x4 transform: 16 numbers in column-major order (Apple's standard matrix layout: the matrix's four columns, one after another; the last column holds the x, y, z position). Reading just the position is enough for most uses; the full transform also carries the object's orientation.

## The ZIP file

The archive is named `IndoorAirMapper-<ProjectName>.zip` (spaces and punctuation in the project name are dropped, for example "Engineering 214" becomes `IndoorAirMapper-Engineering214.zip`), and everything inside it sits under one top-level folder of the same name without the `.zip`.

```
IndoorAirMapper-<ProjectName>/
├── README.txt
├── manifest.json
├── project.json
└── rooms/
    └── <room-folder>/
        ├── room.json
        ├── annotations.json
        ├── samplers.csv
        ├── hvac.csv
        ├── airflow.json
        ├── room-geometry.json          (present when the room has geometry)
        ├── room.usdz                   (present for rooms scanned with RoomPlan)
        ├── captured-room.json          (present when RoomPlan produced one)
        ├── captured-room-data.json     (present when RoomPlan produced one; often absent, see below)
        ├── photos/                     (reference photographs, if any were taken)
        └── training/                   (HVAC training images, only if that feature was turned on)
```

Room folder names come from the room's name, reduced to lowercase ASCII letters, digits, and hyphens (for example "Room 214" becomes `room-214`); if two rooms in a project would produce the same folder name, later ones get `-2`, `-3`, and so on appended. A room the project lists but whose files could not be found is left out of `rooms/` and listed instead in `manifest.json`'s `skippedRooms`, with a reason, so it is never silently dropped without a trace.

Pictures of HVAC candidates that were not confirmed are NOT exported. While the app looks for vents it keeps one small JPEG per candidate (`candidate-thumbnails/<candidate-uuid>.jpg` in the room folder on the iPad) so the researcher can see which object a candidate means. These are camera images of the room: they stay on the iPad, are never copied into an export, and are never written to the log. The corner points and orientation that go with them are stored per candidate in the room's `hvac-candidates.json` (key `thumbnails`), which is itself an on-device file that the export does not include either. When a candidate is rejected its picture is deleted. When a candidate is confirmed, its picture becomes the vent's reference picture: it is stored as one of the room's photos (category `"hvac"`, in `photos/` with the app's own numbering, so it cannot collide with other photos), it is exported like every photo, and the vent's `referencePhotoPath` names it. All candidate pictures of a room are deleted when the room is scanned again.

`captured-room-data.json` (RoomPlan's raw, lower-level capture data) is marked optional by the spec, and on the iPad used during development, saving it failed with an error from Apple's own encoder. When that happens, the app logs it and moves on; the file is simply absent from that room's folder, and nothing else about the export is affected.

## Top-level files

### `README.txt`

Plain text, generated fresh for every export. States the project name, export time, app version, the coordinate system statement above, a description of every file in the archive, and the full provenance vocabulary (see below). It is meant to be the first thing a colleague who was not part of this project opens.

### `manifest.json`

An inventory of the whole export.

| Key | Type | Meaning |
|---|---|---|
| `schemaVersion` | integer | Currently `1`. |
| `appVersion` | string | The app's version at export time. |
| `exportedAt` | date (ISO 8601, UTC) | When the export was built. |
| `projectID` | UUID | The project's permanent ID. |
| `projectName` | string | The project's name. |
| `coordinateUnits` | string | Always `"meters"`. |
| `rooms` | array | One entry per exported room (see below). |
| `skippedRooms` | array | Rooms the project lists that could not be exported, each with `roomID` and a plain-language `reason`. |

Each entry in `rooms` has: `roomID`, `roomName`, `folder` (relative path, for example `rooms/room-214`), `files` (every file in that room's folder with its `path` and size in `bytes`), `hasUSDZ` (boolean), `geometrySource` (`"roomPlan"`, `"fixture"`, or `null` if the room has no geometry yet), and `samplerCount`, `hvacCount`, `photoCount`.

### `project.json`

The project's own metadata: `schemaVersion`, `id`, `name`, `site`, `investigator`, `date`, `notes`, `createdAt`, `updatedAt`, and `rooms` (a list of `{id, name, folder}` in display order). `site`, `investigator`, and `notes` are `null` when not filled in.

## Per-room files

### `room.json`

Details entered by a person about the room itself: `schemaVersion`, `id`, `projectID`, `name`, `folder`, `roomNumber`, `building`, `floor`, `approximateOccupancy`, `activity`, `notes` (all `null` if not filled in), `doorState`, `windowState`, `hvacOperatingState` (each one of `"open"`, `"closed"`, `"partiallyOpen"`, `"unknown"`, or for HVAC operating state `"on"`, `"off"`, `"unknown"`), `scanStatus` (`"notScanned"` or `"complete"`), `geometrySource`, `scanCompletedAt`, `createdAt`, `updatedAt`.

### `annotations.json`

Every sampler, HVAC feature, photo, measurement, and reference point in the room, plus `schemaVersion`, `coordinateUnits`, `coordinateSystem` (the same statement as above, as one string), `roomID`, and `roomName`.

**A sampler** (`samplers`): `id`, `samplerID` (the human-readable label, for example "AE-104"), `samplerType` (for example "AerosolSense", or `null`), `position` (`{x, y, z}`), `transform` (16 numbers), `surfaceNormal` (`{x, y, z}` or `null`), `intakeHeightMeters` (height above the floor, derived from the 3D reconstruction, or `null`), `intakeHeightProvenance` (`"derived"` when `intakeHeightMeters` has a value), `cartridgeID`, `notes`, `createdAt`, `updatedAt`, `provenance` (see below), and `derivedMetrics`.

`derivedMetrics` is calculated by the app from other stored values, never observed directly: `provenance` (always the string `"derived"`), `heightAboveFloorMeters`, `nearestVentMeters`, `nearestSupplyMeters`, `nearestReturnMeters`, `nearestWallMeters`, `nearestDoorMeters`. Every one of these is written as an explicit JSON `null`, never as `0`, when it could not be computed (for example, there is no floor height to measure from, or no vents exist in the room yet). Treat a `null` here as "unknown", never as zero.

**An HVAC feature** (`hvac`): `id`, `type` (`"supply"`, `"returnAir"`, `"exhaust"`, or `"unknown"`), `position`, `transform`, `widthMeters`, `heightMeters`, `areaSquareMeters` (width times height, when both are known), `surfaceNormal` (the plane's normal pointing into the room; **not** the airflow direction), `direction` (the discharge direction a person chose, if any), `dischargePattern` (`"downward"`, `"fourWay"`, `"linear"`, `"custom"`, or `"unknown"`), `detectionMethod` (`"visionAutomatic"` or `"manual"`), `detectionConfidence`, `userConfirmed` (boolean), `notes`, `createdAt`, `updatedAt`, `provenance`, `referencePhotoPath` (the path of the vent's reference picture in this room's folder, for example `photos/004.jpg`, taken when the vent was found automatically and confirmed; an explicit `null` for every other vent).

`detectionConfidence` is one of `"low"`, `"medium"`, `"high"`, or an explicit JSON `null`. It is **a heuristic level, not a probability or a percentage.** It only appears for vents found by automatic detection; a manually added vent always has `null` here, even if it happens to carry a stray internal score. Every automatically detected vent was confirmed by a person before being saved at all, so this field describes how confident the detector's heuristic was, not whether the vent is real.

The instrument fields a future CFD or measurement integration would use (measured velocity, flow rate, temperature, pressure) are deliberately left out of the export entirely in this version, since they are always empty; see `docs/ARCHITECTURE.md`.

**A photo** (`photos`): `id`, `path` (relative to the room folder, for example `photos/001.heic`), `category` (`"roomOverview"`, `"sampler"`, `"hvac"`, `"doorway"`, `"window"`, or `"other"`), `note`, `capturedAt`, `cameraTransform` (16 numbers, or `null`).

**A measurement** (`measurements`): `id`, `label`, `pointA`, `pointB` (each `{x, y, z}`), `distanceMeters`, `createdAt`, `provenance`.

**A reference point** (`referencePoints`): `id`, `label`, `position`, `transform`, `notes`, `createdAt`, `provenance`.

### `samplers.csv`

Columns, in order: `room_id, sampler_id, sampler_type, x_m, y_m, z_m, intake_height_m, notes`.

`intake_height_m` is not typed in by the researcher. It is the height of the placed sampler point above the floor, derived from the 3D reconstruction (the floor of the room model). It is empty when the room model has no floor. In `annotations.json` the same value is `intakeHeightMeters`, with `intakeHeightProvenance: "derived"`.

### `hvac.csv`

Columns, in order: `room_id, hvac_id, type, x_m, y_m, z_m, width_m, height_m, detection_method, user_confirmed`.

Both CSV files follow RFC 4180 (the standard CSV format): lines end with CRLF (`\r\n`), a field is wrapped in double quotes if it contains a comma, a quote, or a line break, and a doubled `""` inside a quoted field means one literal quote character. `room_id` in the CSV files is the room's folder name (for example `room-214`), not its internal UUID; the room's permanent ID is in `room.json` and `manifest.json` if you need to join back to it. Every number uses `.` as the decimal separator no matter what region the iPad or the computer reading the file is set to, and is written to a fixed 4 decimal places. A missing or not-a-number value (for example, no intake height because the room model has no floor) is an empty field, never a `0`; the app never invents a position or a measurement. A text field that starts with `=`, `+`, `-`, or `@` (which some spreadsheet apps would otherwise try to run as a formula) gets a leading `'` added, per standard CSV-injection-safety guidance.

#### Worked example: reading `samplers.csv`

Suppose `rooms/room-214/samplers.csv` contains:

```
room_id,sampler_id,sampler_type,x_m,y_m,z_m,intake_height_m,notes
room-214,AE-104,AerosolSense,1.0000,0.9500,0.5000,1.2000,"Near door, facing hallway"
room-214,AE-105,Apollo,-2.0000,1.2000,-1.0000,,
```

Reading this by hand:

- Both rows are from the room folder `room-214`. To find that room's real name and ID, look up `room-214` in `manifest.json`'s `rooms` list, or open `rooms/room-214/room.json`.
- The first sampler, `AE-104`, is an AerosolSense unit sitting 1.0 m along the scan's X axis, 0.95 m up (its Y coordinate; remember +Y is up), and 0.5 m along Z, measured from wherever the iPad was standing when the scan for this room started. Its intake height, derived from the room model, is 1.2 m above the floor (so this room's floor is at Y = -0.25 m), and it has a note (quoted here because it contains a comma).
- The second sampler, `AE-105`, is an Apollo unit. Its `intake_height_m` field is empty, not `0`, which would mean the height above the floor could not be derived; it has no notes.
- Because each room has its own coordinate frame, you cannot compare `AE-104`'s position directly to a sampler position from a different room; you can only compare it to other positions inside `room-214`, including its own `hvac.csv` and `annotations.json`.

### `airflow.json`

`schemaVersion`, `coordinateUnits`, `roomID`, `settings` (`isEnabled`, `disclaimerAcknowledged`, `showStreamlines`, `gridResolutionMeters`), and `estimate`. `estimate` is an explicit `null` when no estimate was generated for this room; otherwise it has `label` (always `"Estimated Air Movement"`), `provenance` (`method: "qualitativePotentialField"`, `estimated: true`, `measured: false`), `arrows` (each with `hvacID`, `kind`, `origin`, and a unit-length `direction`), `streamlines` (each with `sourceHVACID`, a list of `points`, and how it ended: `"reachedSink"`, `"hitWall"`, `"leftRoom"`, `"maximumLength"`, or `"stagnated"`), and `generatedAt`. There are never any speeds, flow rates, or air-change numbers anywhere in this file.

### `room-geometry.json`

Present whenever the room has geometry. `schemaVersion`, `coordinateUnits`, `source` (`"roomPlan"` or `"fixture"`), `capturedAt`, `surfaces` (walls, doors, windows, openings, and the floor, each a flat rectangle with an `id`, `kind`, `transform`, `dimensions`, and `confidence`), and `objects` (furniture, each a box with an `id`, a RoomPlan `category` name such as "table" or "storage", `transform`, `dimensions`, and `confidence`).

### `room.usdz`, `captured-room.json`, `captured-room-data.json`

These are RoomPlan's and Apple's own file formats, copied byte-for-byte from what RoomPlan produced during the scan. `room.usdz` is a standard 3D model file, openable in Apple's own Quick Look and many 3D tools. `captured-room.json` and `captured-room-data.json` are Apple's own JSON shapes, not ones this app defines, so they carry no `schemaVersion` field of this app's own.

## Provenance vocabulary

Every annotation records how its values were obtained, so observed, user-entered, and estimated information are never mixed up. This table is the same one printed at the end of every export's `README.txt`:

| Field | Value | Meaning |
|---|---|---|
| `placementMethod` | `lidarRaycast` | Measured by aiming at a surface with the iPad's LiDAR during the scan. |
| | `visionProjection` | Found in the camera image and projected onto the scanned surface. |
| | `manualEntry` | Typed in by the user. |
| | `roomModelTap` | Placed on the room model: tapped on the saved 3D room model after the scan, without AR. Only as accurate as the room model. Stored with `trackingQualityAtPlacement` `notAvailable`, because no AR tracking was involved. |
| | `fixture` | Demonstration data, not from a real room. |
| `classificationMethod` | `userConfirmed` | Suggested by the app and confirmed by the user. |
| | `userEntered` | Chosen directly by the user. |
| | `unclassified` | Not classified. |
| `detectionMethod` | `visionRectangle` | Suggested by automatic rectangle detection in the camera image. |
| | `manual` | Added by the user. |
| | `notApplicable` | Detection does not apply. |
| `detectionConfidence` | `low` / `medium` / `high` / `null` | For automatically found HVAC features only: a heuristic confidence level, not a probability. `null` for manual entries. |
| `estimated` | `true` / `false` | Whether the value is an estimate rather than an observation. |
| `trackingQualityAtPlacement` | `normal` / `limited` / `notAvailable` / `unknown` | AR tracking quality when the position was recorded. |
| (on `derivedMetrics`) `provenance` | `derived` | Computed by the app from other stored values. |
| (on `airflow.json`'s estimate) `method` | `qualitativePotentialField` | The airflow model used. Airflow provenance always says `estimated: true` and `measured: false`. |

## Position accuracy

`README.txt` also includes a "Position accuracy" section describing exactly how far a stored position can be trusted, in plain language, with the app's actual tolerance numbers filled in. The authoritative copy of that text and its numbers lives in `docs/AR-SESSION-RULES.md`; read it there. As of this writing that section explains that positions can be off by a small fixed amount plus a distance-dependent term, and points to a per-room `scan-alignment.json` file that records whether raycast samples agreed with the finished room model closely enough to trust.

## `scan-alignment.json`

Every room that was scanned gets a `scan-alignment.json`. It is copied into the room's folder of the export, and `manifest.json` repeats its result for every room.

What the check compares: the room model comes from RoomPlan, the positions of samplers and vents come from LiDAR raycasts of the AR session. After every scan the app takes positions on walls with the camera and measures how far each is from the nearest wall, door, window, or opening of the room model.

```json
{
  "schemaVersion": 1,
  "roomID": "…",
  "checkedAt": "2026-09-27T14:24:49Z",
  "result": {
    "sampleCount": 81,
    "agreeingCount": 28,
    "ignoredSampleCount": 34,
    "medianDistanceMeters": 0.36,
    "verdict": "aligned"
  },
  "userOverride": false,
  "acknowledgedUnchecked": false
}
```

| Field | Meaning |
|---|---|
| `result.sampleCount` | Positions on walls that were compared |
| `result.agreeingCount` | How many of them lie within 10 cm of the room model |
| `result.ignoredSampleCount` | Positions that were left out because they were on a floor, a ceiling, or a sloped surface |
| `result.verdict` | `aligned`: the room model and the positions line up. `suspect`: too few positions lie on the room model. `insufficientData`: too few walls were seen, or the check could not run |
| `notChecked` | Only present when the check did not run, with the reason (`frameNotHeld`, `simulatedCapture`) |
| `userOverride` | `true` when the verdict was `suspect` and the user chose "Continue Anyway" |
| `acknowledgedUnchecked` | `true` when the check could not be made and the user chose "Continue" |

In `manifest.json` every room has `alignmentVerdict` (`aligned`, `suspect`, `insufficientData`, or `null` when the room has no `scan-alignment.json`), `alignmentUserOverride`, and `alignmentAcknowledgedUnchecked`.

**A `suspect` verdict with `userOverride` `true` means positions in that room may not line up with the room model.** The positions are still correct relative to each other, so distances between samplers and vents can be used. Distances to walls and doors, and everything shown on top of the room model, should not be trusted for that room.

The export screen shows a warning (not a failure) for a scanned room without the file ("Scan alignment not recorded", rooms scanned before the check existed) and for a room whose suspect verdict was overridden ("Scan alignment overridden").

