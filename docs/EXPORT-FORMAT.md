# Export format

This describes what is in the files that Indoor Air Mapper exports. It follows the export code in `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Export/`. Where this document and the code disagree, the code is right and this document has to be corrected.

The app exports in three ways, all from the Export screen of a project:

| Button | What you get |
|---|---|
| Export Project | One ZIP with everything: data files, room models, photos. Most of this document is about it. |
| Export 3D Models Only | One `.usdz` file per room, the model of the room as RoomPlan made it. No data files. |
| Export 3D Models With Samplers and Vents | One `.usdz` file per room, drawn by the app: the room with its samplers, vents, doors, and windows. No data files. |

The two 3D exports are described at the end, under "The 3D model exports".

## Two rules that hold for every JSON file

**A value that was not recorded is left out.** The key is not in the file. It is not written as `null`. Test for the key before reading it.

**An explicit `null` is written only where it carries meaning**, so that it cannot be mistaken for zero or for "nobody looked". These are all the places:

| File | Key | What `null` means |
|---|---|---|
| `annotations.json` | every distance in a sampler's `derivedMetrics` | It could not be computed, for example no floor or no vent in the room. |
| `annotations.json` | `detectionConfidence` of a vent | The vent was added by hand, so nothing was scored. |
| `annotations.json` | `referencePhotoPath` of a vent | The vent has no reference picture, or its picture was marked to stay on the iPad. |
| `annotations.json` | `typeSuggestion` of a vent | No suggestion was shown when the vent was saved. |
| `airflow.json` | `estimate` | No estimate was generated for the room. |
| `manifest.json` | `geometrySource` of a room | The room has no geometry yet. |
| `manifest.json` | `alignmentVerdict`, `alignmentVerdictByCurrentRule`, and `alignmentRuleVersion` of a room | The room has no `scan-alignment.json`. |
| `manifest.json` | `worldMapStatus` and `worldMapBytes` of a room | The room has no `world-map.arworldmap` (every room scanned before task 53). `worldMapStatus` alone is `null` when `world-map.json` is missing or cannot be read. |

## Coordinate system

Every position is in the ARKit world coordinate system of that room's own capture session, in meters, right-handed, with +Y pointing up. The README of every export says so, under the heading "COORDINATES AND UNITS":

```
Positions are represented in the ARKit world
coordinate system established during the room
capture session.

Units are meters.
```

Two consequences:

- **Each room has its own coordinate frame.** Positions in one room are not related to positions in another room, also in the same project. There is no coordinate system of the building.
- **The origin is where the iPad was when the scan of that room started.** It is not a corner of the room and not a fixed point in the real world.
- **Every position is in the scan's own frame** (task 133), whether it was taken with the camera or placed by hand in Review in 3D: Review in 3D places on the room model moved into that frame. `room-geometry.json` keeps the model as RoomPlan made it, which differs from the scan's frame only when `scan-alignment.json` has `scanFrameOffset` (below). The samplers' distances in `annotations.json` are worked out on the model moved into the scan's frame. Files of earlier builds of a room with an offset could hold hand-placed positions in the model's numbers; the app moves them into the scan's frame when the room is opened, and the export reads them the same way, so an export never mixes the two.

A pose is written as 16 numbers in column-major order: the four columns of the 4x4 matrix one after another, and the last column holds the position x, y, z. It appears in two forms:

| File | Form |
|---|---|
| `annotations.json` | `"transform": [16 numbers]` |
| `room-geometry.json` | `"transform": {"matrix": [16 numbers]}` |

`annotations.json` also says `"coordinateUnits": "meters"` and `"coordinateSystem": "ARKit world space of the room capture session: right-handed, +Y up, meters"`.

All dates are ISO 8601 in UTC, in whole seconds, with a trailing `Z`.

## The ZIP of Export Project

The archive is named `<App>-<ProjectName>.zip`, and everything in it lies under one folder of the same name without `.zip`. `<App>` is the app's name in letters and digits (`AppIdentity.nameForFiles`): `PhotographAir` in the TestFlight build, `IndoorAirMapper` in a developer build. The examples below use `IndoorAirMapper`.

The ZIP has no ZIP64 records, so it holds at most 4 GB and 65,534 files. A larger project isn't exported, and the app says it is too large for one file (Export 3D Models Only still works).

How the project name becomes part of the file name: letters with accents lose the accent ("Café" gives "Cafe"), letters, digits, and hyphens are kept, everything else is dropped, several hyphens in a row become one, hyphens at both ends are removed, and the result is cut at 64 characters. "Engineering 214" gives `IndoorAirMapper-Engineering214.zip`. A name with nothing left gives `IndoorAirMapper-Project.zip`.

```
IndoorAirMapper-<ProjectName>/
├── README.txt
├── manifest.json
├── project.json
├── hvac-answers.json
├── OntologyTerms.json
└── rooms/
    └── <room-folder>/
        ├── room.json
        ├── annotations.json
        ├── samplers.csv
        ├── hvac.csv
        ├── airflow.json
        ├── opening-states.csv
        ├── opening-states.json
        ├── vent-moves.json
        ├── co2-readings.csv
        ├── co2-sessions.json
        ├── co2-sensor-spot.json        (when the CO2 sensor was placed right after the scan)
        ├── co2-sensor-log-before-setup-<sensor>-<time>.csv   (only when the app changed a sensor's interval)
        ├── room-geometry.json          (when the room has geometry)
        ├── room.usdz                   (when the scan wrote a model)
        ├── captured-room.json          (when RoomPlan produced one)
        ├── captured-room-data.json     (when RoomPlan produced one, often absent)
        ├── scan-alignment.json         (when the scan was checked)
        ├── world-map.arworldmap        (when the scan saved ARKit's map of the room)
        ├── world-map.json              (with world-map.arworldmap)
        ├── level-points.json           (when the scan measured level surfaces)
        ├── photos/                     (when photos were taken)
        └── training/                   (only when training data capture was turned on)
```

The first ten files (room.json to co2-sessions.json) are in every room folder, also for a room that was never scanned.

The pictures of answered vent candidates that the iPad keeps in a room's `answered-pictures/` folder (task 62) are the owner's raw pictures and are not in the export. The same holds for the scan pictures of `dataset-frames/` (docs/VENT-DETECTOR.md), the candidate pictures, `hvac-candidates.json`, `hvac-scan-marks.json` (the outlines the person tapped during the scan; what they became is in `annotations.json` as `markedDuringScan`), and `co2-sensor.json` (the iPad's own handle for the room's CO2 sensor, task 82; the sensor's name is in `co2-readings.csv`). None of these is in the ZIP.

**Pictures marked to stay.** A photo a person marked "Stays on this iPad" on Check pictures is left out of the export: its file, its entry in `photos`, its count in `photoCount`, and the vent's `referencePhotoPath` that named it. It is the same mark the sync reads, kept by the picture's SHA-256 in `people-check.json`, which is not exported. The sync sends only pictures a person let go; an export differs on purpose for a picture nobody has decided about, which still goes, because an export is the person's own record and they choose where it goes. The iPad's own look alone holds nothing back until the person taps Done. A picture whose bytes changed counts as not decided. `training/` has no marks, and goes as it did.

How the room name becomes the folder name: letters with accents lose the accent, everything is made lowercase, every character that is not a letter or digit becomes a hyphen, several hyphens become one, hyphens at both ends are removed, and the result is cut at 48 characters. "Room 214" gives `room-214`, and "Café Lab / 2nd floor!" gives `cafe-lab-2nd-floor`. A name with nothing left gives `room`. When two rooms would get the same folder name, the later ones get `-2`, `-3`, and so on.

A room that the project lists but whose own file cannot be read is left out of `rooms/` and named in `skippedRooms` of `manifest.json` with the reason.

`captured-room-data.json` is RoomPlan's raw capture data. Saving it fails on some iPads with an error from Apple's own encoder. The app logs that and goes on, and the file is then absent.

A room scanned with RoomPlan whose model couldn't be made (the scan is kept on purpose) is exported without `room.usdz`, with `hasUSDZ` false; a model the room has must arrive whole. Before the ZIP is offered, the app opens it again and checks it. The check also compares `manifest.json` with the archive: the counts of samplers, vents, and photos of every room, the size of every file it lists, and that it lists every file of a room folder and no file that is not there. These JSON files must have `schemaVersion` 1: `manifest.json`, `project.json`, `hvac-answers.json`, and each room's `room.json`, `annotations.json`, `opening-states.json` and `room-geometry.json`; `airflow.json` may have 1 to 4 (see there). The others (`vent-moves.json`, `co2-sessions.json`, `world-map.json`, and the files copied as they were saved) carry their own `schemaVersion` and aren't checked by the export. So what `manifest.json` says can be relied on. A photo that `annotations.json` lists but whose file is missing makes the whole export fail, with a message that names the photo. Only paths inside `photos/` are copied. From `training/` only plain files directly in the folder are copied, and only pairs of a picture and the `.json` of the same name. A picture without its `.json`, or a `.json` without its picture, is what a save that was stopped halfway left behind. It is not exported and stays on the iPad.

## Files at the top

### `README.txt`

Plain text, written new for every export. It says the project name, the export time, and the app version, and then explains the coordinates, every file, the accuracy of positions, the scan check, the states of doors and windows, airflow, and the provenance words. It is meant to be the first thing opened by a colleague who was not part of the project.

### `OntologyTerms.json`

Task b102. The lab's term map: which term of the lab's ontology (`dholab/lungfish-ontology`, `lungfish.owl.ttl`)
each LabKey list column, saved word, and field of the six files in the table below means (other files, such as annotations.json, are not mapped). The app ships it (`IndoorAirMapper/Resources`) and puts
it in every export unchanged; sync sends the same file once per device per map (docs/SYNC.md). It is made
by `Tools/ontology-terms.py` (run with `python3 -I`), never by hand: from the ontology's own `labkeyTable`,
`labkeyField` and `labkeyValue` annotations where present, and from the table in the script (taken from the mapping
document of 2026-11-15) otherwise. No column name or saved word of the app changes; old data reads with the map of its
time.

| Key | What it holds |
|---|---|
| `ontology` | `iri`, `name`, `version`, `modified`, `source` (the repository) and `commit` (the ontology commit the map came from) |
| `lists` | per LabKey list (`VentVersions` and the rest): `class` (the term its rows are, or `null`) and `columns`, each column's term or `null` |
| `files` | per export file (`room.json`, `project.json`, `samplers.csv`, `hvac.csv`, `co2-readings.csv`, `opening-states.csv`): `class` and `fields` the same way |
| `values` | per group of saved words (`ventType`, `ventShape`, `openingState`, `openingKind`, `ventDetectionMethod`, `pictureKind`, `co2ReadingSource`, `airChangeMethod`, `airChangeQuality`, `samplerModel`, `hvacOperatingState`): the `property`, the vocabulary `class` (or `null`), and `values`, each word the app saves (`returnAir`, `partiallyOpen`) with its term or `null` |

A term is `{"iri": "http://example.org/lungfish#hasVentType", "label": "has vent type", "matchedBy": "labkeyField"}`;
`matchedBy` is `labkeyTable`, `labkeyField`, `labkeyValue` (the ontology's own annotation) or `mapping` (the
script's table). `null` means no term on purpose: upload bookkeeping such as `sentAt`, or an app detail. The keys are
sorted, so the same ontology always gives the same bytes. The export's check ("Term map parses" on the Export screen) opens it: a map that can't be read stops
the export.

### `manifest.json`

An inventory of the export.

| Key | Type | Meaning |
|---|---|---|
| `schemaVersion` | integer | `1`. |
| `appVersion` | string | The version of the app at export time. |
| `exportedAt` | date | When the export was made. |
| `projectID` | UUID | The permanent ID of the project. |
| `projectName` | string | The name of the project. |
| `coordinateUnits` | string | Always `"meters"`. |
| `rooms` | array | One entry per exported room. |
| `skippedRooms` | array | Rooms that could not be exported, each with `roomID` and `reason`. |
| `ontologyTerms` | string | `"OntologyTerms.json"`, the lab's term map at the top of the ZIP (see above). |
| `ontologyVersion` | string | The version of the lab's ontology the map was made from, for example `"4.18.0"`. |

An entry of `rooms`:

| Key | Meaning |
|---|---|
| `roomID`, `roomName` | The room. |
| `folder` | For example `rooms/room-214`. |
| `files` | Every file of the room folder with `path` (relative to the room folder, for example `photos/001.heic`) and `bytes`. |
| `hasUSDZ` | `true` when `room.usdz` is in the folder. |
| `geometrySource` | `"roomPlan"`, `"fixture"` (demonstration data), or `null`. |
| `samplerCount`, `hvacCount`, `photoCount` | Counts. |
| `alignmentVerdict` | The verdict the room got when it was scanned: `"aligned"`, `"suspect"`, `"insufficientData"`, or `null`. It is `result.verdict` of `scan-alignment.json`. |
| `alignmentRuleVersion` | The version of the rule that gave `alignmentVerdict`. `1` for a scan that does not say. `null` without the file. |
| `alignmentVerdictByCurrentRule` | What the numbers of the scan are worth by the rule of the app that made the export, or `null`. Trust this one. See "The verdict is written twice" below. |
| `alignmentCurrentRuleVersion` | The version of the rule that gave `alignmentVerdictByCurrentRule`. Always a number. |
| `alignmentFindingKind` | `"small"`, `"serious"`, or `null` when the check found nothing or the room has no `scan-alignment.json`. Worked out at export time from the numbers of the scan. |
| | With `"small"` the walls agree and the room can be used as it is, also when a verdict says `"suspect"`. |
| `alignmentUserOverride` | `true` when the verdict was suspect and the user went on anyway. |
| `alignmentAcknowledgedUnchecked` | `true` when the check could not be made and the user went on. |
| `worldMapStatus` | The mapping status of `world-map.arworldmap` when it was saved: `"mapped"`, `"extending"`, `"limited"`, `"notAvailable"`, or `null`. With `"limited"` or `"notAvailable"` the app may not find the room again. |
| `worldMapBytes` | The size of `world-map.arworldmap`, or `null` without it. |

### `project.json`

`schemaVersion`, `id`, `name`, `date`, `createdAt`, `updatedAt`, and `rooms`, a list of `{id, name, folder}` in the order the app shows them. `site`, `investigator`, and `notes` are present when they were filled in.

### `hvac-answers.json`

The user's answers about vents in the rooms of this project. The app keeps every answer it was given on the iPad (one file for the whole app, next to the projects) and learns from them which candidates to offer more or less readily. The export holds the answers of this project's rooms.

Root: `schemaVersion`, `projectID`, `countsFrom` (the date from which the app learns from the answers, set by "Forget what was learned" in Settings; `null` when all count; older answers stay in the file), `answersReadable` (`false` when the app's answers file could not be read; `entries` is then empty), and `entries`, oldest first.

Each entry: `id`, `date`, `projectID`, `roomID`, `outcome` (`"confirmed"`, `"rejected"`, `"addedByHand"`, or `"rejectionTakenBack"`: the user brought back a candidate he had rejected; the earlier `"rejected"` entry of the same `candidateID` stays, and the two together count as no answer), `assignedType` (the type the user gave, for confirmed and added by hand; absent for rejected), `candidateID` (the candidate the answer is about; for a vent added by hand, the nearest candidate of the room within 0.5 m, of any status, also one that was never shown; absent when there was none), `takenOverFromBefore` (`true` for an answer given before the app kept answers, taken over once from the rooms on the iPad; the date is then when the vent was saved or the candidate rejected), `hiddenReason` (for a vent added by hand only: `"tooFewSightings"`, `"scoredLow"`, `"tooSmall"`, `"rejectedBefore"`, `"wasOffered"`, or `"neverSeen"`), and `facts`: `surfaceContext` (`"ceiling"`, `"upperWall"`, `"lowerWall"`, `"floor"`, `"furnitureHeightSurface"`, or `"unknown"`), and, when known, `heightAboveFloorMeters`, `widthMeters`, `heightMeters`, `grilleScore` (0 to 1), `observationCount` (sightings), `positionSpreadMeters`, and `planeFitErrorMeters`. `colorfulness` (0 to 1) and `hasFrame` (task 40) come from the candidate's picture: how many colors it has, and whether it has a frame like a picture. `visionLabels` (task 41) are the words Apple's image recognition gave the picture, each with an `identifier` and a `confidence`. All three are absent for older answers and for a vent the app never saw. `answeredDuringScan` (task 58) is `true` for a candidate the user dismissed with the X on its outline during the scan, and, since the vent bug hunt of build 96, for a vent kept from a mark that was answered in the chooser during the scan; otherwise `false`. `setAsideReason` (audit VENT-9) is, for a vent added by hand, why the room rules had set the nearest candidate aside (the reasons of hvac-candidates.json, for example `"onFurniture"`); absent otherwise and for older answers. When a vent the scan found is deleted, its confirmation is removed from the file and its answered picture with it (the vent bug hunt of build 96). `ventLook` (0 to 1, task 52) is how much the candidate's picture looked like an air vent to Apple's MobileCLIP-S2 image model on the iPad. It is absent from build 88 on, since the app no longer carries the model (task b104, docs/MOBILECLIP.md); an answer given with build 87 or before keeps it as it was, and it is absent for older answers and when the model was not available. `shape` (task 57) is the shape the app saw the candidate as: `"rectangle"` for the rectangle search, or, for a candidate the trained vent detector saw (task 59, docs/VENT-DETECTOR.md), the label it gave most often: `"square"`, `"round"`, `"slot"`, `"floor"`, `"wall"`, or `"fan"`; absent for older answers and for a vent the app never saw. `source` (task 59) is the search that saw the candidate first, `"rectangle"` or `"detector"`, and `seenByDetector` how many of its sightings were boxes of the detector; both absent for older answers and for a vent the app never saw. `detectorConfidence` (task 60) is the best confidence the detector gave any of its boxes of the candidate, 0.5 to 1; absent for older answers and when the detector never saw it. `boxSource` (task 65) says where the corners of the detector's boxes of the candidate came from, as most of its detector sightings had it: `"rectangle"`, a rectangle of the rectangle search inside the box, of at least 60 percent of its area, or `"detectorPlane"`, the box laid on a plane at its center (the plane of its center hit, or since task 87 the plane the depth inside the box shows), with its sides where the rays through the middles of its edges meet that plane (the vent bug hunt of build 96; before, the size it had in the picture at that depth); absent for older answers and when the detector never saw it. The detector is on by default from build 55 (task 60) and can be turned off in Settings, Diagnostics.

What the app learned is never written as a number: the file holds only the answers. The exported `annotations.json` does not list rejected candidates; their answers are here.

## Files of a room

### `room.json`

What a person entered about the room.

Always present: `schemaVersion`, `id`, `projectID`, `name`, `folder`, `doorState`, `windowState`, `hvacOperatingState`, `scanStatus`, `createdAt`, `updatedAt`, `recordedWhileSendingWasOff`.

Present when recorded: `roomNumber`, `building`, `floor`, `approximateOccupancy`, `activity`, `notes`, `geometrySource`, `scanCompletedAt`, `labChoice`, `location`. A room that was never scanned has neither `geometrySource` nor `scanCompletedAt`.

| Key | Values |
|---|---|
| `doorState`, `windowState` | `"open"`, `"closed"`, `"partiallyOpen"`, `"unknown"`. The answer for all doors or all windows of the room. |
| `hvacOperatingState` | `"on"`, `"off"`, `"unknown"`. |
| `scanStatus` | `"notScanned"`, `"complete"`. |
| `geometrySource` | `"roomPlan"`, `"fixture"`. |
| `recordedWhileSendingWasOff` | `true` when something of the room was recorded while Send to the lab was off (docs/SYNC.md, "Recorded while sending was off"), or the room stayed with a project made then. |
| `labChoice` | Only with `recordedWhileSendingWasOff` `true`: what the person chose on the room's screen. `"notAskedYet"` (no answer yet; the room stays on the iPad), `"keptOnThisIPad"` (Keep on This iPad: it stays for good), or `"sentToTheLab"` (Send to the Lab: it goes as any room, its pictures after Check Pictures). |
| `location` | Task b109: where the iPad was when the room's last scan started (taken once, up to 15 seconds after the start; Scan Again takes it again). An object: `latitude` and `longitude` (degrees, WGS 84, as iPadOS gives them), `horizontalAccuracyMeters` (how far off it may be), `isApproximate` (`true` when the person allowed only an approximate location), `takenAt` (ISO 8601), and since task 90 `placeName` (the street and town Apple Maps gave for it, for the room screen; absent until Apple answered with one). Absent for a room last scanned before task b109, a scan where the person said no to the location question, and the demo project. |

### `annotations.json`

Always present: `schemaVersion`, `coordinateUnits`, `coordinateSystem`, `roomID`, `roomName`, and the five lists `samplers`, `hvac`, `photos`, `measurements`, `referencePoints`. A list without entries is written as an empty list.

Present when recorded: the list `openings`. It is left out when no door or window has a name or a changed drawing. Exports made before the list existed do not have it.

**A sampler** (`samplers`)

Always present: `id`, `samplerID` (the label a person reads, for example "AE-104"), `position` (`{x, y, z}`), `transform`, `createdAt`, `updatedAt`, `provenance`, `derivedMetrics`.

Present when recorded: `samplerType` ("AerosolSense", "Apollo", "OOTA" since task 105, or the type typed under Other), `surfaceNormal` (`{x, y, z}`), `notes`.

The app asks the user to mark the sampler at its air intake. The export names the value by what is known, the marked position. There is no intake height and no cartridge ID in the export.

`derivedMetrics` holds values that the app computed from other stored values. They were never observed directly: `provenance` (always `"derived"`), `heightAboveFloorMeters`, `nearestVentMeters`, `nearestSupplyMeters`, `nearestReturnMeters`, `nearestWallMeters`, `nearestDoorMeters`. Each is a number or `null`. Read `null` as "not known", never as zero.

**An HVAC feature** (`hvac`)

Always present: `id`, `type`, `position`, `transform`, `dischargePattern`, `detectionMethod`, `detectionConfidence`, `userConfirmed`, `referencePhotoPath`, `typeSuggestion`, `createdAt`, `updatedAt`, `provenance`.

Present when recorded: `widthMeters`, `heightMeters`, `areaSquareMeters`, `surfaceNormal`, `direction`, `blowsBothWays`, `notes`, `airAnswer`, `plateTiltDegrees`.

`areaSquareMeters` is the width times the height of the vent as recorded, computed by the app. It is absent when a side is not known.

| Key | Values and meaning |
|---|---|
| `type` | `"supply"`, `"returnAir"`, `"exhaust"`, `"unknown"`. |
| `dischargePattern` | `"downward"`, `"fourWay"`, `"linear"`, `"custom"`, `"unknown"`. |
| `detectionMethod` | `"visionAutomatic"` (found by the app in the camera image) or `"manual"` (added by the user). |
| `detectionConfidence` | `"low"`, `"medium"`, `"high"`, or `null`. A level from a heuristic, not a probability and not a percentage. Only for vents that were found automatically. |
| `surfaceNormal` | The normal of the surface the vent is on, pointing into the room. It is not the direction of the air. |
| `direction` | The direction of discharge that a person chose. |
| `blowsBothWays` | `true` when the air also leaves opposite to `direction` ("To two sides"). Left out otherwise. |
| `referencePhotoPath` | The picture of the vent that the app kept when the vent was confirmed. The path is relative to the room folder, for example `photos/001.heic`, and the picture is also in the list `photos`. `null` when no picture was kept, or when it was marked to stay on the iPad. |
| `typeSuggestion` | What the software suggested when the vent was confirmed, or `null`. |
| `plateTiltDegrees` | How far the vent's plate leans from the wall, floor or ceiling it lies on, in whole degrees, as the scan measured it (task b111): a whole number from 16 up (the lean is rounded first, fix round 2). Only for a vent the scan found whose facing was measured as a plane through four corners in every sighting (never from a detector box's single center hit, fix round 1) and whose measured facing (`surfaceNormal`) leans more than 15 degrees from the surface of the room model it lies on; the plate leans the way `surfaceNormal` leans. Left out for a flat vent, for every vent placed by hand, and for a vent moved with Move after the scan. A vent turned in its plane, or given a typed position, keeps it (its plate's lean is unchanged). When a new scan of the room turns the surface so the measured facing no longer leans more than 15 degrees from it, the vent is drawn flat although the field stays. Older files don't have it, and their vents read as flat. |
| `airAnswer` | The answer to "Does air come out of it, or go in?" (task 66): `airComesOut` (saved as a supply), `airGoesIn` (a return, or an exhaust for a fan), `cannotTell` (the answer "Not sure") or `systemOff` (no longer asked since design batch A, found in older files only), both saved as type `unknown`. Left out when the type was not asked this way. |

`typeSuggestion` has `suggestedType`, `likelihood` (`"likelyVent"`, `"unsure"`, `"unlikelyVent"`), `confidence` (`"low"`, `"medium"`, `"high"`), `source` (`"rules"` or `"appleIntelligence"`, the model on the iPad), `acceptedByUser`, and `suggestedAt`. It is not a measurement. The saved `type` is always what the person chose. Every vent that was found automatically was confirmed by a person before it was saved.

Measured velocity, flow rate, temperature, and pressure are not exported. The app does not measure them.

**A photo** (`photos`)

Always present: `id`, `path` (relative to the room folder, for example `photos/001.heic`), `category`, `capturedAt`.

Present when recorded: `note`, `cameraTransform` (16 numbers).

`category` is one of `"roomOverview"`, `"sampler"`, `"hvac"`, `"doorway"`, `"window"`, `"other"`.

**A measurement** (`measurements`)

Always present: `id`, `pointA`, `pointB` (each `{x, y, z}`), `distanceMeters`, `createdAt`, `provenance`. Present when recorded: `label`.

**A reference point** (`referencePoints`)

Only rooms with points placed before design D have them: the app no longer offers the Reference Point tool, and points saved before are kept, drawn and exported as before. Always present: `id`, `label`, `position`, `transform`, `createdAt`, `provenance`. Present when recorded: `notes`.

**A door or window** (`openings`)

What the user set for a door or window of the room model. A door or window without any of it has no entry.

Only doors and windows of `room-geometry.json` are listed. After a rescan the app can still hold details of a door of the scan before. They are not exported, because the door they belong to is not in the export. A room without `room-geometry.json` has no list.

Always present: `surfaceID`, the `id` of the door or window in `room-geometry.json`.

Present when set: `name` (the name the user gave, in place of the app's own such as "Door 1"), `hingeFlipped`, `swingFlipped`. The two flips are only ever `true`. They are left out when the user did not flip.

The room scan does not record where the hinge of a door is or which way the door swings. The app draws a guess. `hingeFlipped` and `swingFlipped` say that the user turned the guess around. They are the user's choice for the drawing. They are not a measurement.

```json
"openings": [
  { "hingeFlipped": true, "name": "Hall door", "surfaceID": "0A300000-0000-4000-8000-000000000001" }
]
```

### `samplers.csv`

Columns, in this order:

```
room_id,sampler_id,sampler_type,x_m,y_m,z_m,height_above_floor_m,notes
```

`height_above_floor_m` is the height of the sampler's marked position above the floor. It is derived from the room model. It is not typed in and not measured on the device itself. It is empty when the room model has no floor. In `annotations.json` the same value is `derivedMetrics.heightAboveFloorMeters`.

### `hvac.csv`

Columns, in this order:

```
room_id,hvac_id,type,x_m,y_m,z_m,width_m,height_m,detection_method,user_confirmed,blows_both_ways
```

`hvac_id` is the UUID of the vent, the same as `id` in `annotations.json`. `detection_method` is `visionAutomatic` or `manual`. `user_confirmed` is `true` or `false`. `blows_both_ways` is `true` for a supply whose air leaves to two opposite sides, otherwise `false`; it comes last, so older scripts keep their column numbers.

### Rules for all CSV files

- They follow RFC 4180 and are UTF-8. Lines end with CRLF.
- A field is put in double quotes when it holds a comma, a quote, or a line break. A quote inside such a field is written twice.
- `room_id` is the folder name of the room, for example `room-214`, not its UUID. The UUID is in `room.json` and `manifest.json`.
- Every number has `.` as the decimal separator, whatever the region of the iPad, and 4 decimal places.
- A number that is missing or not a number is an empty field, never `0`.
- A value that rounds to zero from below is written `0.0000`, never `-0.0000`.
- A text field that starts with `=`, `+`, `-`, `@`, a tab, a carriage return, or a line feed gets a `'` in front, so that spreadsheet programs do not run it as a formula. Remove that `'` when reading the file with a script.

#### Worked example: reading `samplers.csv`

Suppose `rooms/room-214/samplers.csv` holds:

```
room_id,sampler_id,sampler_type,x_m,y_m,z_m,height_above_floor_m,notes
room-214,AE-104,Apollo,1.0000,-0.2100,0.5000,0.7500,"Near door, facing hallway"
room-214,AE-105,AerosolSense,-2.0000,0.4100,-1.0000,1.3700,
room-214,AE-106,,0.3000,-0.1500,2.2000,,
```

Reading it by hand:

- All three rows are from the room folder `room-214`. The name and the ID of that room are in `manifest.json` under `rooms`, and in `rooms/room-214/room.json`.
- `AE-104` is an Apollo that was marked 1.0 m along the X axis of the scan, 0.21 m below the origin (Y is up, so a negative Y is below the height the iPad had when the scan started), and 0.5 m along Z. The marked position is 0.75 m above the floor of the room model. That is the height of a table, which fits a sampler that was marked where it stands. The note is in quotes because it holds a comma.
- `AE-105` was marked 1.37 m above the floor and has no note.
- `AE-106` has no type and no height above the floor. The field is empty, not `0`: the room model of this example has no floor, so the height could not be derived. In a real file either every row of a room has a height or none has.
- `y_m` and `height_above_floor_m` are not the same number. `y_m` counts from the origin of the scan, `height_above_floor_m` from the floor.
- Each room has its own coordinate frame. The position of `AE-104` can be compared with other positions in `room-214`, in this file, in `hvac.csv`, and in `annotations.json`. It cannot be compared with a position from another room.

### `airflow.json`

Always present: `schemaVersion`, `coordinateUnits`, `roomID`, `settings`, `estimate`.

`schemaVersion` is `4` for a file with the picture of task 74 (`qualitativeJetAndDraw`, long jets that fade), `3` for a file with the picture of task 68, `2` for a file with the picture of task 50 (`qualitativeFanAndDraw`, fans of short lines; in version 2 furniture could hide a place), and `1` for a file written before. An older file is exported as it was saved; the app works the picture out again, and saves it as version 4, when the room is opened.

`settings` has `isEnabled`, `disclaimerAcknowledged`, `showStreamlines`, `gridResolutionMeters`, and `detail` (`"less"`, `"normal"`, `"more"`). Since design D there is no alert before the airflow: `disclaimerAcknowledged` is set when airflow is first switched on for the room. `showStreamlines` is still written but no longer read: the lines are always drawn, and `detail` `"less"` draws fewer of them.

`estimate` is `null` when no estimate was generated. Otherwise:

| Key | Meaning |
|---|---|
| `label` | Always `"Estimated Air Movement"`. |
| `provenance` | `method` (`"qualitativeJetAndDraw"`; `"qualitativeFanAndDraw"` in a file written by task 50 to 73, `"qualitativePotentialField"` in one written before task 50), `estimated` (`true`), `measured` (`false`). |
| `arrows` | One or more per vent (a four-way diffuser has four): `hvacID`, `kind`, `origin`, and `direction` of length 1. An arrow into a return or exhaust also has `lengthMeters`. |
| `streamlines` | Pathways: `sourceHVACID`, `points` (a list of `{x, y, z}`), `termination`, `kind`, and `throwLengthMeters` (version 4): the length the line fades over, the plausible upper throw of its vent, or the way a ceiling jet went to the wall when that is longer. A picture choice, never a measured throw. Only in files written before task 50, when the pathway has both parts: `driftStartIndex`. |
| `drawRings` | One per return or exhaust: `hvacID`, `center`, `normal`, and `radiusMeters`, the grille's longer side (at least 0.3 m). Its arrows start on this ring. |
| `roomAirMixedLabelPosition` | Where the picture says once "Room air: mixed": a point near the middle of the free floor, 1 m above it, outside every return's or exhaust's ring and more than 0.375 m from every jet line, seen from above. Absent when no such point is free. |
| `gridArrows` | Present only at detail "more": arrows all over the room, each with `origin` and `direction` of length 1. |
| `ventNotes` | Present when the picture treats a vent in a special way: `hvacID` and `kind`. |
| `notEstimatedMarks` | Present when the room has a room model: a list of `{x, y, z}`, points on the floor where the estimate has nothing to say. The list can be empty. |
| `lessSurePoints` | Present when the room has a room model (version 3): points on the floor, on the same grid, where furniture lies on every straight line from a supply's air. They are estimated, one step less sure, and are not drawn. The list can be empty. |
| `roomNotEstimated` | `true` when fewer than a third of the grid's places could be estimated (version 3). The picture then says one line, "This room's air couldn't be estimated from the vents placed.", and `notEstimatedMarks` is empty. Absent otherwise. |
| `generatedAt` | When the estimate was made. |

| Key | Values |
|---|---|
| `kind` of an arrow or a pathway | `"supplyDischarge"`, `"returnIntake"`, `"exhaustIntake"`. A pathway of a file written before this key existed has none and leaves a supply. |
| `termination` | How a pathway ended: `"throwSpent"` (its upper throw is used up), `"hitWall"` (a wall met head on, or furniture), `"metAnotherJet"` (version 4: another supply's jet is the stronger one there), `"leftRoom"`, `"maximumLength"`, `"stagnated"`. Older files may also have `"reachedSink"`. |
| `kind` of a vent note | `"noPathwayBlocked"`, `"noRoomModel"`, `"insideFurniture"`, `"coveredByFurniture"` (a supply with furniture over it, every pathway from it ends under that furniture), `"shortWayToOutlet"` (a return or exhaust within 1.5 m of the supply, the straight distance with the height in it; part of its air may go there without passing through the room). Since task b85 there is no `"noPathwayOutsideRoom"` or `"movedOntoRoomSurface"`: a vent outside the room model is moved into it when saved (`vent-moves.json`). The app leaves those two out when it reads an older file, so no export has them. |

**What the picture claims, and what not (task 74).** Air leaves each supply as a jet, drawn as a bundle of long lines. The bundle opens by about 22 degrees in all (the spread of a jet, CIBSE; the spread is physics, the length is not). A four-way or slot diffuser in a ceiling sends its jet pressed to the ceiling (the Coanda effect): its lines run level along the ceiling to the wall and turn down the wall there. A downward diffuser in a ceiling leaves at a 30 degree dip, a floor register's air rises, and a wall register's goes out level. A floor register at the foot of a wall (its center within 0.20 m of a wall and 0.25 m of the floor) sends its air up and, over the first 0.5 m, bends it into the room until it leans 45 degrees off the vertical, toward the middle of the floor and away from the wall (task 68, a choice for the picture). A line that meets a wall, the floor, or the top of the room at an angle runs on along it; one pressed to the ceiling or the floor that meets a wall head on turns down or up the wall; a free jet that meets a wall head on ends there, since nothing says which way along the wall it spreads. Large furniture (0.8 m or more on its longest side) ends a line, and so does the place where another supply's jet is the stronger one. A line is drawn to the plausible upper throw of its vent, fifteen times the longer side, 3 to 12 m (`throwLengthMeters`), and fades over that length: strong and full width at the vent, lighter and thinner further on. Along a ceiling it runs on to the wall whatever that length. The length is a choice for the picture: how far a real supply's air goes depends on its flow rate, which a scan cannot see, so the line fades instead of ending in an arrow. A return or exhaust draws air only from about one grille width, drawn as short arrows inside a dotted ring; no line is ever led to a return. Where no jet passes the room air is called mixed: the picture does not say which way the air goes there. Direction arrows (`gridArrows`) are kept only where a jet line passes within 0.375 m, seen from above.

**The fan picture (files of task 50 to 73, versions 2 and 3).** The same bundles, but each line only six times the longer side of its vent long, 1 to 4 m, and no line ran along a wall. These files are read as they are and worked out again when the room is opened.

**Air stream and general drift (files written before task 50).** A pathway that leaves a supply has two parts. The air stream is the part inside the throw of the supply, where the air still moves as the supply sent it. General drift is the part after it: the likely way the air moves on toward a return or exhaust. `driftStartIndex` is a whole number, the index into `points` of the point where the air stream ends and general drift begins. The first point has index 0. A pathway without the key is air stream from its first point to its last. How far a real air stream reaches depends on the flow rate, which a scan cannot observe. Where the app puts the change is a choice for the picture, not a measurement.

**The length of an arrow.** `direction` always has length 1 and says nothing about speed. `lengthMeters` is on the arrows into a return or exhaust. It is how long the arrow is drawn, so that it ends just short of the grille. It is never a speed. An arrow without it is drawn at the usual length.

**Not estimated.** `notEstimatedMarks` are points just above the floor, on the grid of the arrows. At such a point the influences of the vents cancel each other, or walls (the floor, a closed door or window) stand between the place and every place a supply's air is: its grille, a point every half meter along each of its jet lines, and each line's end. The estimate says nothing there. It does not say that the air is still. It may be still or mixed. Since task 68 furniture never hides a place: air goes around it, so furniture on every line makes the place a step less sure (`lessSurePoints`), not unestimated. In files of version 2 and older a large closed piece of furniture could hide a place too. When fewer than a third of the places can be estimated, no marks are written and `roomNotEstimated` is `true`.

Files written before these keys existed do not have them.

No file holds a speed, a flow rate, or an air change rate. The whole estimate is a picture from a simple model, not a measurement.

### `opening-states.csv` and `opening-states.json`

The states of doors and windows, and how they changed over time. Both files are in every room folder. A room without any change has a CSV with the header line only and a JSON with two empty lists.

Each door and window can have its own state: `open`, `partiallyOpen`, `closed`, `doesNotOpen` (a window that cannot be opened), or `unknown`. A door or window without a state of its own follows the answer for all doors or all windows in `room.json`. A door without either starts from what the room scan saw. Every change is kept. Nothing is overwritten.

Columns of `opening-states.csv`, in this order:

```
room_id,entry_id,entry_kind,target,surface_id,target_name,surface_kind,old_value,new_value,occurred_at,recorded_at,source,refers_to_entry_id,note
```

| Column | Meaning |
|---|---|
| `entry_kind` | `change`: a new state. `correction`: replaces the state of an earlier wrong entry, which is named in `refers_to_entry_id` and stays in the file. `note`: a note added later to the entry in `refers_to_entry_id`, with no new state. |
| `target` | `surface` (one door or window), `allDoors`, `allWindows`, or `hvacRunning` (is the heating or air conditioning running: `on`, `off`, `unknown`). |
| `surface_id` | For a `surface`: the `id` of the door or window in `room-geometry.json`. Empty otherwise. |
| `target_name` | The name when the entry was made, for example "Door 2". |
| `surface_kind` | `door` or `window`. Empty for the answers for the whole room. |
| `old_value` | The state before. Empty when it was not recorded. |
| `occurred_at` | When the change happened. It can be earlier than `recorded_at` when the user entered a change afterwards. |
| `source` | `user` (set in the app) or `scan` (from the room scan). |

The rows are in the order the entries were made. The current state of a target is its last entry by `occurred_at` that no correction replaced.

`opening-states.json` has `schemaVersion`, `roomID`, `entries`, and `currentStates`.

An entry has `id`, `kind`, `target` (`{kind, surfaceID}`, where `surfaceID` is present for a surface), `targetName`, `occurredAt`, `recordedAt`, and `source`. Present when recorded: `surfaceKind`, `oldValue`, `newValue`, `refersToEntryID`, `note`.

`currentStates` has one entry per door and window of the room model, doors first: `surfaceID`, `name`, `surfaceKind`, `state`, and `basis`. `basis` says where the state comes from: `"own"` (set for this door or window), `"roomWide"` (the answer for the whole room), `"scan"` (from the room scan), or `"none"` (not known).

The name a user gave a door or window, and whether the user flipped the hinge or the swing of the drawing, are in the list `openings` of `annotations.json`.

### `vent-moves.json`

Task b85. A vent (supply, return, or exhaust) whose saved place is outside the room model is moved into the room: onto the nearest point of the nearest surface (the ceiling, a wall, or the floor, each measured to its part inside the room; the way the vent faces decides only between two within 10 cm of each other), 5 mm in front of it, facing into the room. Any distance: a vent 2 cm behind a wall and one 2 m outside are both moved, and a move of more than 0.5 m is marked `far`. The saved vent changes, so `annotations.json`, `hvac.csv`, the 3D view and the estimate all show it where it is now. It happens whenever a vent is saved and once each time a room is opened (rooms saved before task b85, or a room whose model changed with a new scan). A room without a scan has no room model, and its vents are never moved. No screen says a vent was moved; Settings > Diagnostics counts the moves on the iPad.

The file has `schemaVersion` (1), `roomID`, and `records`, oldest first; an empty list for a room where nothing was moved. Each record:

| Key | Meaning |
|---|---|
| `id`, `recordedAt` | The record and when it was made. |
| `hvacID`, `ventType` | The vent (its `id` in `annotations.json`) and its type: `"supply"`, `"returnAir"`, `"exhaust"`, `"unknown"`. |
| `source` | Where it was being saved when it was found outside: `"cameraPlacement"`, `"cameraMove"`, `"turned"` (Rotate on the camera screen), `"edited"`, `"scanOutlineKept"` (an outline tapped during the scan), `"scanCandidateKept"` (found by the app and kept), `"reviewPlacement"`, `"reviewMove"` (Review in 3D), `"roomOpened"` (saved outside before, found when the room was opened), `"estimateFallback"` (the Estimated Air Movement still had to put it on a surface for the estimate; its saved place was not changed). |
| `placementMethod`, `detectionMethod` | From the vent, as in `annotations.json`. |
| `from`, `to` | Its place before and after, `{x, y, z}` in meters. |
| `distanceMeters` | How far it moved. |
| `surface` | `"ceiling"`, `"wall"`, or `"floor"`. |
| `outside` | Which way it was outside: `"outsideWalls"` (seen from above), `"aboveCeiling"`, `"belowFloor"`. Empty for an `estimateFallback` of a vent inside the room that faces into a surface close in front of it. |
| `surfaceDistanceMeters` | From its saved place to the nearest part of that surface in the room model. |
| `surfaceNearby` | `true` when that was 0.5 m or less. |
| `turnedToFaceRoom` | `true` when it faced away from the room and was turned to face into it (its plate, `surfaceNormal` and `direction` turn together). |
| `far` | `true` for a move of more than 0.5 m. |
| `appBuild` | The app's build number. |
| `outcome` | `"moved"`, `"notMovedOutlineOpen"` (the walls of the scan don't close, so it was left where it was saved; the estimate's own snap still puts it on its surface for the estimate), or `"notMovedNoSurface"` (the room model had no surface to put it on). When not moved, `to` is `from`, `distanceMeters` is 0, and `surface` is the one its facing says. |

A vent counts as outside when it is more than 1 cm above the ceiling, below the floor, or outside the walls seen from above. The ceiling over a spot is the highest top of the walls around it (the nearest wall and every wall at most 1 m farther), so in a room of two heights a vent under the taller part is never taken for one above the ceiling. Outside the walls is judged only when the walls of the scan close into one outline: at least three walls, each end of a wall's foot meeting the end of exactly one other within 15 cm. Then a vent more than 1 cm out, with at least six of eight level rays from it saying outside, is moved. When the outline doesn't close (a gap, a missing wall, a partition standing across the room), a vent that looks outside is left where it was saved and recorded as `notMovedOutlineOpen`; with two walls or fewer nothing is judged sideways. The estimate's own snap still puts a vent just behind a wall onto it, for the estimate only, and that is recorded as `estimateFallback`. A case found again when the room is opened, or by a later estimate, is recorded once.

### `co2-readings.csv`

Task 82, task 89. The readings of the room's CO2 sensor (an Aranet4). In every room folder; a room without a reading has the header line only.

Every reading of a room comes from a guided session (`co2-sessions.json`). While a session runs and a screen of the room is open (the room screen, the CO2 page, or a camera screen of the room after the camera's first 15 seconds) the iPad notes the sensor's current reading as the sensor announces it over Bluetooth, no connection needed. Stop connects once, downloads the sensor's own log, and keeps only the readings between the session's start and stop. Nothing else on the sensor (the hours it spent in a bag) enters the room. The file on the iPad is append only: a reading, once written, stays, and a reading with the sensor and the second of one already there is not written again (unless it has the CO2 the one already there lacks).

Columns, in this order:

```
time,co2_ppm,temperature_c,humidity_percent,pressure_hpa,sensor_id,source,session
```

| Column | Meaning |
|---|---|
| `time` | ISO 8601 in UTC, whole seconds. For a reading of the sensor's log: worked out from the sensor's interval and the age of its newest reading at the time of the download (the newest reading is that age before the download, the others one interval apart before it). For a reading seen in passing: the time of the announcement less the age the sensor gave. |
| `co2_ppm` | Whole parts per million. |
| `temperature_c` | Degrees Celsius, two decimals (the sensor counts twentieths). |
| `humidity_percent` | Relative humidity, one decimal. |
| `pressure_hpa` | Hectopascal, one decimal. |
| `sensor_id` | The sensor's name as it announces it, for example `Aranet4 12345`. |
| `source` | `live`: seen in passing while a screen of the room was open. `history`: from the sensor's log. |
| `session` | The `id` of the session in `co2-sessions.json`. Empty for a reading outside any session. `before guided sessions` for a reading of a file of build 72 (seven columns, the whole log of the sensor, backpack hours included): those were kept as they were, and count for nothing. |

A value the sensor had none for is an empty field (the sensor stores such numbers while it calibrates). The rows are in the order the iPad got them, not in time order. The same measurement can be in the file twice, once `live` and once `history`, a few seconds apart: two readings of one sensor within 30 seconds are one measurement, and the `history` one is the one to keep (its times have the sensor's own spacing). The same `history` measurement can also be in the file twice, once with an empty `co2_ppm` and once with it (a log download of build 96 that came back short on CO2, then a whole one): the one with `co2_ppm` is the one to keep. Since task 92 a download short on CO2 isn't kept at all. The numbers of this file keep the sensor's own precision, not the four decimals of the position files.

The LabKey list `CO2Readings` gets one row per reading of a session, with its `session` (docs/SYNC.md). Readings outside a session are never sent as rows.

### `co2-sensor-log-before-setup-<sensor>-<time>.csv`

Aranet says that changing a sensor's interval rearranges the log it holds. So before the app changes the interval, it downloads the sensor's whole log and saves it here, one file per download, for example `co2-sensor-log-before-setup-Aranet4-12345-20270115T080000Z.csv` (the sensor's name with anything but letters and digits as `-`; the time in UTC, of the iPad). A sensor already at one minute gets no download and no file, and neither does an empty log.

The columns are those of `co2-readings.csv`: every `source` is `history` and every `session` is empty. The file is never written again. It can hold hours from anywhere the sensor has been, so it doesn't count for the room: it isn't in `co2-readings.csv`, belongs to no session and gets no row in any LabKey list. Only the minutes of a finished session of this room that was still waiting for its log are copied from the download into `co2-readings.csv`, as a log read at Stop would.

It reaches the lab with the room's files, under `sensor/` (docs/SYNC.md), and is in the export as it is on the iPad. A file that exists but can't be read fails the room's export.

The setup runs as soon as a sensor is chosen on the start sheet (or the sheet chooses the last one by itself), not at Start: that is the owner's choice (2026-11-25, audit CO2UI-5), so the sensor is ready by the time the person taps Start. Since task 92, finished readings of other rooms still waiting for the sensor's log get their minutes from the same download first.

### `co2-sessions.json`

A file that can't be read is moved aside on the iPad as `co2-sessions-unreadable-<UTC time>.json` before anything can be written over it, so its readings can still be recovered by hand. It stays in the room's folder on the iPad and isn't part of this export's format.

Task 89. The room's guided CO2 sessions, oldest first: `{"schemaVersion": 1, "sessions": [...]}`, an empty list for a room without one. A session:

| Key | Meaning |
|---|---|
| `id` | The session's id, as in the `session` column of `co2-readings.csv`. |
| `roomID`, `sensorID` | The room, and the sensor's name (`Aranet4 12345`). |
| `purpose` | `spot-reading`. Named for the next steps of the field protocol, not used yet: `colocation`, `screen`, `decay`. |
| `startedAt`, `stoppedAt` | ISO 8601, whole seconds. No `stoppedAt` while the session runs. |
| `stoppedBySensorLimit` | Build 84: `true` when the reading stopped by itself at its last safe date, the moment the Aranet4's log (5,040 readings, so 3.5 days at one a minute) was full and would start writing over the reading's first minutes. `stoppedAt` is then that date: the start plus 5,040 times the sensor's interval (60 seconds when the interval wasn't known, so it comes early rather than late), even when the app was closed then and noticed later. Absent for a reading the person stopped, and in older files. |
| `placement` | `position` (`{x, y, z}` in meters in the room's scan, placed with the camera; absent when the person chose Not placed) and `heightMeters` (from the floor, as the person gave it; absent when not given), and `frameAlignment` (task 118: how the frame was lined up when the camera placed the sensor, as in a position's provenance below; absent when not placed or placed before any position check). |
| `notes` | What the person wrote. |
| `logReadAt` | When the sensor's log was downloaded after the stop; absent until it was. |
| `sensorIntervalSeconds` | The sensor's logging interval at the start, when the iPad knew it. |
| `clockMovedSeconds` | Build 98: how far the iPad's clock was moved while the reading's minutes came in (from the start to the stop and to the log's download), in seconds, negative when it was set back, when more than 60. The page then offers no air exchange for the reading and says why, since the sensor's minutes can't be lined up with its start. Absent when no move was seen, and when the iPad restarted in between (the steady clock starts again then, so the check can't be made). The iPad compares against its own mark of the steady clock at the start (its start id and seconds since it started), which stays on the iPad: it is in neither the export nor the file sent to the lab. |
| `logAgedOffBefore` | The sensor's oldest reading when the log was read, only when this reading's earliest minutes had already gone by then. With `logReadAt`, the read covered part of the reading. Without it, every minute had gone. A download that is empty, or that holds none of the reading's minutes while the sensor may still have them, sets neither. |
| `air` | What the person said on the air exchange form (the fresh air form before build 84) and what came of it; absent until then. `peopleChanges`, `airChangedAt`, `airChangedSources`, `refusal` (why Work out gave no number the last time: `noRoomSize`, `tooFewReadings`, `noPeople`, `tooLittleChange`, `airChangesTooClose`, `airChangesNotPinned`, `sensorInterval` (the sensor logged less often than every minute), `clockChanged` (see `clockMovedSeconds`), or `notWorkedOut` for any other failure; absent with a number and in older files), `estimate` (CAiMIRA's fit, kept beside the answer: `volumeCubicMeters`, `airChangesPerHour` and `litersPerSecond` (one each per stretch between the times the air changed), `exhalationRate`, `rootMeanSquarePPM`, `readingsUsed`, `fitsTheReadings`, `infectionRiskPercent`, `exposedPeople`, `modelVersion`; its `exhalationRate` is 0 when nobody was in the kept minutes, where the fit has no breath to find, and `levelsOffAtPPM` is present when the fall after everyone left was levelling off well above outdoor air, with `fitsTheReadings` false), and `airCleanerRunning` (true when an air cleaner ran; `estimate.infectionRiskPercent` is then absent; absent in files from before the question). Each of `peopleChanges` is `at` (a time), `people` (how many were in the room from then on) and, except the first, `timeSource`. `peopleChanges` and `airChangedAt` are what Work Out the Air Exchange last used, so `peopleChanges` is an empty list when only `fallQuestion` has been answered so far. `fallQuestion` is below. |
| `quality` | `minutesRun`, `settling`, `kept`, `flagged`, and the flagged minutes per reason: `stuck`, `moved`, `breath`, `gap`. A minute flagged for two reasons counts once in `flagged` and once under each reason. The flight recorder's line: "2 h 10 min, 118 minutes kept, 7 flagged: moved 5, breath 2". The screens say the length, and what was left out only when something real was. |

`air.exchange` is the fresh air by the free-background method (task b85j), the answer the screens show since then
(from build 86, the rise's rough answer instead once the person used it: see `riseAnswer` below);
`air.estimate` beside it is the CAiMIRA fit, kept for comparison with the published tool. With an `exchange` saved,
no screen shows CAiMIRA's number, its doubt or its refusal: a reading with no rate says the new method's reason (the
owner, 2026-11-06). A reading worked out before task b85j (an `estimate` and no `exchange`) shows none of it either:
it asks to be worked out again, and its `estimate` stays in this file as it was. Absent until Work Out the
Air Exchange (Work out the fresh air before build 84) ran with this build, and in older files. The method and every number in it are in the task's report
(`.superpowers/sdd/2026-09-27-indoor-air-mapper/task-b85-free-background-fit-report.md`); none was set from the
owner's rooms, and none is yet measured on held-out buildings.

| Key | Meaning |
|---|---|
| `method` | `fallAfterEveryoneLeft`: the fall after a people row of 0, or one where people left and someone stayed (`peopleDuringFall`), the background free: C = B + (C0 - B) e^(-rate t) on five-minute means, after a settle (`settleSkipMinutes`: 30 minutes, or half the time constant of a first fit of the whole fall when that is shorter, never under 15). The whole-reading fit (`wholeReadingWithPeople`) is never the answer: it is `wholeReadingFit`. `riseAfterPeopleCame` (task b92; switched off in build 85, on from build 86, task b97: an `exchange` has it only when the person tapped Use the Rough Answer, see `riseAnswer` below): when no fall gives a rate, the rise after people came into a settled room, C = Css - (Css - C0) e^(-rate t) with the level and the start free, on five-minute means less the incoming air's drift (read as the straight line of the flat start). The stretch runs from a settled start (CO2 flat within three minute-noises for at least 20 minutes) at a marked arrival, or at the first sustained rise after it when none is marked, to the first of: a later row of the form, a sustained fall, the end of the reading. Read only when the form names people: a marked arrival, or people on the form when an unmarked rise began. The drift is read on the flat start up to 5 minutes before the rise, and comes off only when a straight line explains the flat start at least as well (within a 95 percent chi-square allowance) as the tail of an earlier fall at the rise's own rate; otherwise no rate (`flatStartUnclear`). A rate only when even the slowest rate of the range times the stretch's hours is at least 1, the fit passes the fall's poor-fit rule, the 95 percent range (joined with the fits at the drift two standard errors either side and at no drift at all) lies within 50 percent either side, and an unmarked stretch runs at least an hour (a marked one 30 minutes); always `rough`, with the reason `fromARise`, and no incoming air (`backgroundPPM` absent, `incomingAir` `unclear`). |
| `quality` | `good`, `rough` or `none`. |
| `reasons` | Why it isn't good: `noFallReadings`, `tooShort` (under 60 minutes after the settle), `tooLittleChange` (under 100 ppm), `notAFall`, `poorFit` (the five-minute means' error over 3 times their own noise, `meanNoisePPM`, read from short lags of the minute readings since build 83 and the minute noise over the square root of 5 before it; or R squared under 0.94), `shorterThanHalfATimeConstant` (these six give no rate), `shorterThanATimeConstant`, `smallExcess` (under 200 ppm above the background), `backgroundUnsettled`, `rangeOpen`, `wideRange` (the 95 percent range more than 20 percent either side), `breathingUnsettled`, `breathingDoesNotFit` (someone stayed, and their breath even at the lowest rate people have, 0.002 L/s, would need incoming air below 380 ppm: no level is given; before build 83 it was an adult's rate), `shortFastFall` (defined, but no build writes it yet: Work Out doesn't apply the rule, audit SENS-6), `morePeopleLikely` (since task 93, first when present, on the finished reading's chosen fall only: a rise beside that fall, held for tens of minutes and climbing faster than the people named could make the room rise, was set aside as breath, so more people were likely there; the CO2 page asks, nothing is guessed), `fromARise` (from build 85: the rate came from the rise after people came in), `clockChanged` (from build 98: the iPad's clock was moved during the reading, see `clockMovedSeconds`; the only reason then, no rate and no `riseAnswer`); and the note `monitorNearPeople`. `noSettledRise`, `notARise`, `riseDidNotBend` and `flatStartUnclear` name why the rise gave no rate; they are never an `exchange`'s reason, since the fall's reason stays then, and are found in `riseAnswer` (task b97). |
| `ratePerHour`, `rateRange` | Air changes an hour with the room's surroundings, and its 95 percent range (a list of two numbers, low then high, from the profile of the error; every range in `exchange` is written this way). Absent with quality `none`. |
| `backgroundPPM`, `incomingAir` | The level of the air coming in, and `outdoorLike` (within twice the sensor's stated error of 420 ppm), `houseAir` (above that: mostly air from the rest of the building) or `unclear`. |
| `stretch` | `{start, duration}` of the readings the fit used. From build 84, a stretch that starts at a row of 0 people with no later people row ends at the lowest point before a clear rise (someone came back), not at the end of the reading. From build 85 (task b92) it ends at the first sustained upturn: once CO2 has fallen 100 ppm, the mean of the last 10 minutes of readings more than 4.5 of its noises above the bottom's level for at least 5 minutes in a row (and at least three readings), not counting what the screening set aside (a breath on the sensor, for example). The noise is read at the bottom only (second differences of the 10-minute means over the 90 minutes up to the bottom), never over the fall; the bottom's level is the lower of the median of the last half hour of means and the lowest mean of the last hour plus 1.5 noises. The stretch ends where the rise began: the last mean within half a noise of the bottom's level less 10 minutes, or the lowest mean of the half hour before less 5 minutes, whichever is earlier. Build 84's rule (a rise of 100 ppm) stays beside it, and whichever comes first ends the stretch. A calibration step the screening finds (`calibrationStep`) is no return: since task b93 each step after the stretch's start has its own size (the jump between the straight lines through its two sides) taken out of the readings after it, so the bottom's level, the means and their noise carry straight across the step with no wait; a step before the stretch's start changes nothing. (Task b92 instead waited about 40 minutes after a step, and a small return that began in that time was found late or not at all.) In build 84 only a rise of 100 ppm ended it, so a return that rose less stayed in the fall. |
| `timeConstantsCovered`, `minuteNoisePPM`, `settleSkipMinutes`, `peopleDuringFall`, `volumeCubicMeters` | The rate times the stretch's hours; the stretch's minute-to-minute noise; the settle skipped; how many people stayed in the room during the fall (0: everyone left; then `backgroundPPM` is the fitted level less their breath at 0.00365 L/s each); the room's size used. |
| `incomingAirSpanPPM` | With someone still in the room: the incoming air's level at the most and the least breathing people have (0.0053 to 0.002 L/s each). `incomingAir` is outdoor-like only when the whole span is, house air only when the whole span is above outdoor air, and unclear (no level) when it straddles. |
| `infectionRiskPercent`, `riskLeftOut` | CAiMIRA's infection estimate worked out with this rate, only when the incoming air is outdoor-like (CAiMIRA takes the incoming air as free of virus). Otherwise `riskLeftOut` says why there is none: `noRate`, `houseAir`, `incomingAirUnclear`, `airCleaner`, `nobodyInTheRoom` (nobody on the form, or, since task 97, nobody in the room during any reading), `noRoomSize`. An answer worked out before build 97 keeps the number it was saved with, which took the whole reading as one stretch, until Work Out runs again; nothing marks it stale. |
| `riskHours` | The hours the estimate took the people to be in the room together (audit SENS-3, since task 93): each visit on the form, from a row with people to the row where the count drops to 0 (or to the end of the reading when someone stayed), added up, so a morning and an afternoon visit both count (since review 2 of task 93). Since task 97 (Eli's choice "Separate visits") the estimate itself takes each visit as its own time in the room, with the air changing at the answer's rate in between, so the room clears between visits; these hours are still the sum. A single visit gives the same estimate as before. Before, the whole reading counted, the empty hours that gave the rate included. Absent without an estimate and in files from before. |
| `meanNoisePPM`, `minuteCarry` | The noise of a five-minute mean the poor-fit rule held the fit to (its error may be at most three times this), and how much of one minute's noise carried into the next (0 to 0.9). Both come from the minute readings less the fitted curve, at lags of 1 to 5 minutes, through an AR(1); missing in answers worked out before build 83, and where a lag had too few pairs (then the rule used `minuteNoisePPM` over the square root of five). |
| `fit` | The fall's fit: `ratePerHour`, `rateRange`, `rangeIsOpen`, `backgroundPPM`, `startExcessPPM`, `backgroundBounds`, `backgroundOnBound`, `rootMeanSquarePPM`, `rSquared`, `points`, and `residualCorrelation`: the lag-one correlation of the five-minute residuals, bias corrected and held to 0 to 0.9, by which the range was widened (an effective count of the means: the range's bound grows by (1 + rho') / (1 - rho') and Student's t takes the effective count's degrees of freedom, from the exact table under 10). |
| `wholeReadingFit` | The whole-reading fit: the answer for `wholeReadingWithPeople`, the cross-check beside a fall's answer otherwise. `ratePerHour`, `rateRange`, `litersPerSecond`, `backgroundPPM`, `startPPM`, `perPersonLitersPerSecond`, `perPersonRange`, `breathingOnBound`, `rootMeanSquarePPM`, `rSquared`, `stretch`. |
| `setAsides` | Each stretch the screening left out, with `start`, `end` and `reason`: `breathNearMonitor` (a rise faster than the room can rise, 1.5 x 60,000 x people x 0.0053 / volume ppm a minute, then back down; without the 1.5 when the sensor sat within 1 m of a seat or bed), `monitorOutdoors` (a 3 C drop within 10 minutes and a reading of outdoor-like CO2, 380 to 480 ppm, near it; a lost reading isn't needed since fix round 1, as the Aranet4 keeps its own log while carried), `missingReadings` (more than 3 intervals apart), `calibrationStep` (a step in the sensor's level with nothing else changing; since task b93, judged against the local trend: a straight line through up to 40 readings on each side, the jump between the two lines at the step more than 4.3 of its own noises (the noise never less than the two sides' own spread about their lines), most of it at once (the medians of the 3 readings nearest the step on each side), seen from each side, still more than 2.75 of its noises when read with a smooth curve that bends once (anywhere in the two sides, 2 or more readings from the step) fitted under it, both sides smooth about their lines, and the temperature within 1 C; the noise is the reading's own, as a share of the sensor's stated error at each level, with the part that carries from minute to minute. Before, the medians of 10 readings each side were compared, so a steep smooth fall or rise could read as a step). The screens say at most that a stretch was left out. |
| `monitorNearPeople`, `placement` | Whether the sensor sat within 1 m of a sofa, chair or bed, and the placement check: `heightAboveFloorMeters`, `nearestSeatOrBedMeters`, `nearestWindowOrDoorMeters`, `nearestSupplyVentMeters`, `verdict` (`{"fine": {}}`, `{"notPlaced": {}}`, or `{"advice": {"_0": [...]}}` with `fartherFromSeatOrBed`, `raiseToHeadHeight`, `lowerToHeadHeight`, `fartherFromWindowOrDoor`, `fartherFromSupplyVent`). Since build 85 (task b91) the height that passes is 0.5 to 2.2 m above the floor, so a table top passes: `raiseToHeadHeight` means under 0.5 m and `lowerToHeadHeight` over 2.2 m (before, 1.1 to 2.2 m). The names didn't change. Since task 132 the advice `fartherFromSeatOrBed` also counts a toilet, where a person sits, so the sensor is kept a metre from it; `monitorNearPeople` and `nearestSeatOrBedMeters` still count a sofa, chair or bed only, so the fresh air estimate reads them as before. Absent when the sensor wasn't placed with the camera. |

**The rough answer from the rise (task b97, build 86).** When no fall gives a rate, the reading's page offers the rise's
rough answer (Use the Rough Answer), and the person can take it back (Leave It Out). Three keys of `air` say what
happened. All three are absent in files from before build 86.

| Key | Meaning |
|---|---|
| `riseAnswer` | The rise after people came in, its own result, in the same shape as `exchange` (`method` `riseAfterPeopleCame`): `quality` `rough` with `ratePerHour`, `rateRange` and the reason `fromARise`, or `quality` `none` with why it gave none (`noSettledRise`, `notARise`, `riseDidNotBend`, `flatStartUnclear`, `tooShort`, `tooLittleChange`, `poorFit`). Written by every Work Out the Air Exchange whose form names people (a marked arrival, or people on the form), also when a fall gave the answer and when the person didn't use it, so each such reading compares the two methods on real air. Its `riskLeftOut` is `incomingAirUnclear`: the rise can't tell what the incoming air held, so it gives no infection estimate. Absent when the form names nobody. |
| `roughAnswerUsed` | `true` while the person uses the rough answer: `exchange` is then the rise's answer (the same as `riseAnswer`). `false` when a rise was read and its answer isn't used: offered and not used, left out with Leave It Out, or replaced by a fall's rate on a later Work Out (a firm answer replaces a used rough one by itself). Absent when no rise was ever read; a missing key means not used. |
| `fallAnswer` | While the rough answer is used: the fall's own result (its reason, since it had no rate), so Leave It Out brings it back. Absent otherwise. |

A used rough answer stays used through a later Work Out while no fall gives a rate and the rise still does (with the
new rise's number). When the rise then gives none, it is dropped and `exchange` is the fall's result again. The flight
recorder logs each tap with the rate and range (`co2 rough answer used`, `co2 rough answer left out`) and the rise's
result at each Work Out (`co2 air rise`). The screens show the rough answer only on a stopped reading's page, the past
list and the Airflow panel of Review in 3D (only once used, as "About 0.8 air changes an hour (a rough answer)"); the
range is never on a screen. Review in 3D shows a firm answer from any reading before a newer rough one.

`air.estimate.fitsTheReadings` (the CAiMIRA fit's own check, a 60 ppm margin) now gates nothing on a screen for a
reading with an `exchange`: it is part of the comparison in this file and in Settings > Diagnostics.

Every value in `exchange` that is a word (quality, reasons, method, incoming air, set-aside reasons, placement advice
and verdict, `riskLeftOut`) reads as `unknown` when a later build wrote one this build doesn't know, so the file
still loads.

`air.fallQuestion` is what the app asked about a fall of the CO2 in the finished reading, and what the person answered (build 78). It says when CO2 fell and nothing about why: an open window and an emptied room make the same fall. Absent when no question was answered, which covers a reading with no clear fall, a fall a row of the form already spoke of, a question shown and left alone, and files from before the question. A rule of the app and not a measurement: it is unmeasured on held-out buildings. The rule is `CO2FallFinder`.

| Key | Meaning |
|---|---|
| `suggestedAt` | The time the app suggested: the first minute of the clear fall that gives the air exchange (build 84), or of the reading's first clear fall when none does (as in earlier builds, and in every reading answered before build 84). Never changes, whatever happens afterwards. |
| `fromPPM`, `toPPM` | The running median at the fall's top and bottom. |
| `answer` | `everyoneLeft`, `airChanged` (a window, door, or fan changed), or `neither`. |
| `answeredAt` | When the person tapped it. |
| `rowAt` | Where the row made by the answer stands, as of the last save. Equal to `suggestedAt` when untouched, different when the person moved it, absent for `neither` and after the row was removed. |

To tell a suggested time from a typed one, read its source: `airChangedSources` (one per `airChangedAt`, same order) and `timeSource` on each of `peopleChanges` except the first. Values: `roomLog` (from one door's or window's own change in the room's log, untouched), `fallAnswer` (from the answer, untouched), `untouchedDefault` (the time a new row started with, which the person left: nobody chose it), `typed` (the person set it), `unknown` (from a later build, or a file before these fields). Both are absent in older files, whose times can't be told apart: a time equal to `rowAt` came from the answer, and any other may have been typed or left at its default. When `rowAt` differs from `suggestedAt`, the person moved it. The row only appears in those lists once Work Out the Air Exchange has been tapped after the answer, so a `rowAt` that isn't in them hasn't been used by the `estimate` beside it.

The checks, per whole minute from the start (the first reading of the minute; starting values from the field protocol, to be revised after the validation rooms, `CO2SessionRules`):

| Flag | When |
|---|---|
| settling | The first 5 minutes. Neither kept nor flagged. |
| stuck | The same CO2, temperature and humidity for 5 readings in a row. |
| moved | A temperature step of 2 C or more within 10 minutes, or a pressure step of 1.5 hPa or more within 5 minutes: the shortest stretch that holds the step; stretches within that window of each other are one (out and back). |
| breath | A rise of 150 ppm or more over 3 minutes or less that falls back to within 50 ppm of where it rose from within 10 minutes: the minutes from the rise to the fall. |
| gap | A minute without a reading. |

A kept minute is past the settle, has a reading, and has no flag.

### `co2-sensor-spot.json`

Task 111. Where the CO2 sensor was placed on the Room Scanned screen, with the camera of the scan itself, before the
room had a reading. Only in a room where that was done. The room's next Start a Reading sheet opens with this spot
chosen, and the reading keeps it in its own `placement` as any spot placed with the camera. The file stays as it was
afterwards, with the reading that started from it, so the spot stays known whatever happens to that reading.

Task 117: a spot counts for 24 hours after Place Here. After that the Start a Reading sheet opens as if nothing was
placed, so the person places the sensor again, and the file stays (it is never deleted) with `notUsedBecause` and
`notUsedAt` saying it was not used. A spot of an earlier scan is not marked: it was replaced, not too old. A spot
older than 24 hours with neither key was simply not read again on the iPad (the room's screen was not opened since).

| Key | Meaning |
|---|---|
| `schemaVersion` | 1. |
| `position` | `{x, y, z}` in meters in the room's scan, where Place Here put the sensor. |
| `placedAt` | When Place Here was tapped, ISO 8601, whole seconds. |
| `scanCapturedAt` | `capturedAt` of the scan it was placed in (`room-geometry.json`). A spot whose scan is no longer the room's (the room was scanned again) is never offered to a reading. |
| `readingID` | The `id` in `co2-sessions.json` of the reading whose sheet opened with this spot; absent until one did. |
| `readingKeptIt` | `true` when that reading kept this spot, `false` when the person placed it again or chose Not placed; absent with `readingID`. |
| `notUsedBecause` | Task 117. Why the spot was never used, set the first time the room's screen or CO2 page read it after that: `"tooOld"` (placed more than 24 hours before) or `"placedTimeUnknown"` (no `placedAt`, or the iPad's clock was set back more than a minute before it). Absent while the spot counts, and absent when a reading started from it. |
| `notUsedAt` | When that was found, ISO 8601, whole seconds; absent with `notUsedBecause`. |

### `room-geometry.json`

Present when the room has geometry. `schemaVersion`, `coordinateUnits`, `source` (`"roomPlan"` or `"fixture"`), `capturedAt`, `surfaces`, and `objects`.

A surface is a flat rectangle in the local XY plane of its `transform`, with its normal along local Z.

Always present: `id`, `kind`, `transform` (`{"matrix": [16 numbers]}`), `dimensions`, `confidence`. Present when recorded: `doorIsOpen` (doors only, what the scan saw) and `parentID` (the wall a door or window is in).

An object is a box centered on its `transform`: `id`, `category` (a name from RoomPlan such as "table" or "storage"), `transform`, `dimensions`, `confidence`, and `attributes` when RoomPlan gave any.

| Key | Values and meaning |
|---|---|
| `kind` | `"wall"`, `"door"`, `"window"`, `"opening"`, `"floor"`. RoomPlan gives no ceiling. |
| `dimensions` | `{x, y, z}`. For a surface: width, height, and thickness (usually 0). For an object: the full size along its own X, Y, Z. |
| `confidence` | `"low"`, `"medium"`, `"high"`, `"unknown"`. RoomPlan's own confidence. |

`doorIsOpen` is what the scan saw and is never changed afterwards. The state of a door now is in `opening-states.json`.

### `world-map.arworldmap` and `world-map.json`

Present for rooms scanned since task 53. `world-map.arworldmap` is ARKit's map of the room as it was at the end of the scan, an `ARWorldMap` archived with `NSKeyedArchiver` (secure coding). It holds the anchor that marks the origin of the scan. "Annotate in AR" on a later visit starts the AR session from it, so ARKit can find the room again and the positions placed then are in the coordinate frame of the scan. Before anything is placed, the position is confirmed against the room model, as after an interruption. Only ARKit on an iPad can read the file. A new scan of the room replaces both files. Later in the session of the scan a better map can replace them while the position is confirmed. A later visit never does (docs/AR-SESSION-RULES.md, "Only the session of the scan writes the map"). Files of earlier builds may hold a map from a later visit.

`world-map.json`:

| Key | Meaning |
|---|---|
| `schemaVersion` | `1`. |
| `roomID` | The room. |
| `savedAt` | When the map was saved. |
| `mappingStatus` | The weakest mapping status of the last camera frames before the map was taken: `"mapped"`, `"extending"`, `"limited"`, `"notAvailable"`. The map is saved whatever it is. |
| `bytes` | The size of `world-map.arworldmap`. |
| `anchorCount` | The anchors in the map. |
| `includesTheMarker` | `true` when the anchor on the origin of the scan is in the map. |
| `secondsToGetTheMap` | How long ARKit took to hand the map over. |
| `savedOn` | When the map was taken: `"endOfScan"`, `"statusImproved"`, `"cameraScreenClosed"`. Missing means `"endOfScan"`. |
| `session` | The session that took the map: `"scan"` (`"comeBack"` is a known value, but no build writes it). Missing in files of earlier builds, where a `savedOn` other than `"endOfScan"` may be a later visit. |

### `scan-alignment.json`

Present when the scan was checked. The room model comes from RoomPlan, and the positions of samplers and vents come from LiDAR raycasts of the AR session. Both should be in the same coordinate frame, but a scan can come out with its room model turned against the positions. So after every scan the app takes positions on the walls and the floor with the depth sensor and compares them with the room model. The floor is compared when at least 20 positions on it were seen. A file of an earlier version of the app can have a verdict `"suspect"` for the floor from fewer positions than that. Such a verdict says little.

| Key | Meaning |
|---|---|
| `schemaVersion` | `1`. |
| `roomID` | The room. |
| `checkedAt` | When the check ran. |
| `result` | See below. |
| `userOverride` | `true` when the verdict was suspect and the user went on anyway. |
| `acknowledgedUnchecked` | `true` when the check could not be made and the user went on. |
| `notChecked` | Present only when the check did not run at all: `"frameNotHeld"` or `"simulatedCapture"`. |
| `scanFrameOffset` | Task 118. Present only when the end of the scan measured, with strong evidence, that the scan's own frame (where every position taken with the camera lies) and the room model disagree sideways: `turnDegrees` and `shiftXMeters`, `shiftZMeters` take a point of the scan's frame to the room model (a turn about the vertical axis, then the shift on the floor plan); `turnErrorDegrees` is the turn's standard error, `residualMeters` the median distance of the scan's wall samples from their walls after it, `wallSamples` how many it rested on. Every later position check lines the room up with the model moved back into the scan's frame. |
| `scanFrameMeasured` | Task 118. How the end of the scan's measurement of its own frame came out: `strong` (with `scanFrameOffset`), `withinTwoCentimeters`, `weak` or `notMeasured` (too little seen, no depth, or more than 30 cm or 5 degrees, which is not believed). Missing in rooms scanned before it; those rooms keep build 100's rule for come back corrections until they are scanned again. |

`result`:

| Key | Meaning |
|---|---|
| `verdict` | `"aligned"`: the room model and the positions line up. `"suspect"`: they do not. `"insufficientData"`: nothing can be said. |
| `findingKind` | How much what the check found weighs. `"small"`: the walls agree and the scan can be used as it is, also with a verdict `"suspect"`. `"serious"`: the positions may not line up with the room model, or that could not be checked. |
| | Absent when the check found nothing, and in a file of an earlier version. For such a file the app works the kind out from the numbers. See "Small and serious findings" below. |
| `reason` | Present when the verdict is not aligned. `"wallsDoNotMatch"`: the room model is turned or shifted sideways. `"floorHeightDoesNotMatch"`: it is shifted up or down. `"tooFewWallSamples"`, `"tooFewFloorSamples"`: too little was measured. `"tooFewWallDirections"`: walls of one direction only were seen, and a shift along them cannot be seen on them. `"noDepthData"`: the camera frames had no depth. `"noFloorInModel"`: the room model has nothing to take the height of the floor from. |
| `sampleCount` | Positions on walls that were compared, counted as what was seen. See "How positions are counted" below. |
| `agreeingCount` | How many of them lie on a wall, door, window, or opening of the room model. |
| `directions` | One entry for every way that walls face and that was judged. See "Wall directions" below. An empty list in a file of an earlier version, and when no direction could be judged. |
| `medianDistanceMeters` | The median distance of the compared positions from the room model. Present when something could be compared. |
| `wallDirectionCount` | Directions of walls that had enough positions to be judged. |
| `floorSampleCount` | Positions on what was taken for the floor: the lowest level that faces up. |
| `floorWasJudged` | `false` when the floor was not judged: fewer than 20 positions on it were seen, or what was seen lies above the floor of the room model and can be furniture. The verdict then comes from the walls alone. In a file that does not have this key, read it as `true` when `floorOffsetMeters` is present. |
| `floorOffsetMeters` | How far the floor that the camera found is from the floor of the room model. Present when the floor was judged. |
| `floorFoundMeters` | How high what was taken for the floor lies over the floor of the room model, negative when it lies under it. Present also when the floor was not judged. |
| `underFloorSampleCount` | Positions that face up and lie under what was taken for the floor. They are left out. Positions that the depth sensor got wrong, or, since task 91, a real level under the floor (steps going down, a sunken area, the reflections in a glossy floor): when at least 20 positions lie at the floor of the room model, they are the floor, and what lies lower is counted here. Before task 91 the lowest level with 20 positions was the floor, so an older file can have `floorFoundMeters` on such a level; the app reads that floor as the floor of the room model when `samplesAtModelFloorCount` is 20 or more. |
| `floorLowestMeters`, `floorHighestMeters` | The lowest and the highest of the positions that were taken for the floor, as heights over the floor of the room model. `floorFoundMeters` is the one in the middle. |
| `samplesAtModelFloorCount` | Positions that face up and lie within 5 cm of the floor of the room model, whatever was taken for the floor. |
| `wallDirectionsHardlySeenCount` | Ways that walls face that had positions, but too few to be judged. |
| `uprightFacingsSeen` | Build 78. The ways upright surfaces faced in the check, a wall and the wall opposite being two, whether or not they face a wall of the room model. Missing in older files. |
| `floorLevelBelowCameraMeters` | Build 78. How far the level taken for the floor lay under the camera, in the middle of its samples. Missing when that isn't known and in older files. |
| `floorHasALevelUnderIt` | Task 91. True when the floor was the level at the floor of the room model with a level of at least 20 samples under it (steps going down, a sunken area, the reflections in a glossy floor). Missing when there is no such level and in older files. |
| `floorMovedSinceTheScan` | Never in this file, like the next one. |
| `floorChangeSinceScanMeters` | Never in this file. It belongs to the position checks that follow a scan, which are not stored: how far the floor lay from where the check of the scan found it. The same holds for the reason `"floorHeightChanged"`. |
| `ignoredSampleCount` | Positions that were used for neither test: on ceilings, table tops, or sloped surfaces, or without a usable normal. Never negative. A file of an earlier version can have a negative number here. Read that as "not recorded". |
| `furnitureSampleCount` | Positions on furniture of the room model. They count neither for nor against. |
| `facingNoWallCount` | Positions on upright surfaces that face no wall of the room model: corners, chair backs, people. They are not counted as positions on walls. |
| `depthSampleCount` | Positions that the depth sensor measured. Only these are used. |
| `anchorSampleCount` | Positions from ARKit's own map. They are refused and only counted. |
| `ruleVersion` | The version of the rule that gave the verdict. `1` for a file that does not say. |

A file written by an earlier version of the app has fewer keys in `result`. Read a missing count as "not recorded".

**Wall directions.** An entry of `directions` has these keys. The last five are in files written since task 43.

| Key | Meaning |
|---|---|
| `facingDegrees` | The way the walls face on the floor plan, into the room, from 0 up to 360 degrees. 0 is along +X, 90 is along +Z. |
| `sampleCount` | Positions on walls of this direction that were compared. |
| `agreeingCount` | How many of them lie on their walls. |
| `isCluttered` | `true` when the direction has less than its share on its walls and is excused, so what is in the way are things in front of these walls. Such a direction does not make the verdict suspect. Since task 91 the check after a scan excuses every direction that fails unless both walls of one axis fail (since task 125 two such walls are excused when each keeps a quarter on it, at most a quarter of its misses lie behind it, a clean wall stands on the other axis, and the walls show no turn, which `excusedWithTheWallOpposite` records; and a direction is marked too when it passes once the positions that miss it and lie in or just over furniture of the room model are left out, which the counts here still include), a direction that fails has less than a quarter of its positions on its walls, fewer than two axes at least 45 degrees apart have a direction with its share, or the floor was judged and does not agree. A position check excuses one direction only, when the walls opposite to it have their share and all other walls agree. `false` in a file that does not have the key. A file written before task 91 is judged again from its shares by the rule of today, so a scan that was called serious for furniture along two walls is small today. |
| `inOpeningCount` | Positions whose ray met a wall of this direction inside a door, a window, or an opening of the room model, or within 10 cm of one. They are left out and not in `sampleCount`: a door can sit back in its frame, stand open, or be glass. Absent in older files. |
| `turnDegrees` | Task 125. How far the positions on the walls of this direction were turned against those walls about straight up, in degrees, as the check after the scan read it from a straight line through them (each wall by itself, weighted by its positions). Absent when too little of the walls was seen to say, and in older files. |
| `excusedWithTheWallOpposite` | Task 125. `true` when the check after the scan excused this direction together with the walls opposite, both with things in front of them; `false` when the two had that shape and were not excused (the walls showed a turn, no clean wall stood on the other axis, there was a second such pair, or the scan was serious for another reason). Absent otherwise and in older files; such a pair in a file is excused again only when this says `true`. |
| `inFrontCount`, `behindCount` | Of the positions that do not lie on their walls, how many lie in front of the walls (on the side of the room) and how many behind them. Nothing real lies behind a wall except through glass, slats, an open door, or a recess, or where the room model put the wall in front of the surface. Absent in older files. |
| `inFrontMedianMeters`, `behindMedianMeters` | The median distance from their walls of the positions in front and of those behind. Absent when there are none. |

Walls that face each other are two directions, 180 degrees apart. What lies in front of one wall says nothing about the wall across the room, so each is judged on its own. The share of a direction is `agreeingCount` divided by `sampleCount`. A room model that is shifted along one pair of walls shows as a low share in the directions across that shift, while the other directions can still be high.

**Small and serious findings.** The verdict is a record of what the check found. What it means for the use of the room is the kind. A finding is small only when the walls pass: more than half of the positions on walls lie on the room model, of all together and of every direction that is not excused as cluttered, the median distance is within 15 cm, and walls of two directions were seen. Then the positions are held in place by the walls, and these findings do not change that:

| Finding | In the file |
|---|---|
| One wall direction could not be read well | `isCluttered` of a direction is `true` |
| A wall direction was hardly seen | `wallDirectionsHardlySeenCount` is over 0 |
| The floor was found at another height than the floor of the room model | `reason` is `"floorHeightDoesNotMatch"`, `floorFoundMeters` says where |
| The floor was not compared | `floorWasJudged` is `false` |

With a small finding the app asks nothing and placing is open. `userOverride` stays `false`. Heights above the floor come from the room model in every case, so a floor that the depth sensor read elsewhere does not change them. Everything else is serious: walls that do not match, walls that could not be checked, and a scan whose check did not run.

**How positions are counted.** During a long scan the app takes far more positions than it keeps. It keeps a thinned set that is spread over the whole time of the scan, and every kept position stands for the ones that were left out. The counts in `result` are counts of what was seen, not of what was kept, so they can be in the thousands after a long scan. Shares are taken from these counts.

A suspect verdict with `userOverride` means that positions in that room may not line up with the room model. The positions are still right relative to each other, so distances between samplers and vents can be used. Distances to walls and doors, and everything shown on top of the room model, should not be trusted for that room.

**The verdict is written twice**

The rule of the check was made stricter after the first rooms were scanned. A verdict is only as good as the rule that gave it, so `manifest.json` has two verdicts for every room.

| Key in `manifest.json` | What it is |
|---|---|
| `alignmentVerdict` with `alignmentRuleVersion` | The verdict of the scan, by the rule of that time. The same as `result.verdict` and `result.ruleVersion` of `scan-alignment.json`. |
| `alignmentVerdictByCurrentRule` with `alignmentCurrentRuleVersion` | What the same numbers are worth by the rule of the app that made the export. It is worked out at export time from the numbers in `result`. No new measurement is made. |

`scan-alignment.json` has the first verdict only. It is the file as it was saved after the scan. The second verdict is in `manifest.json` only.

The second verdict is never better than the first. A verdict that was not aligned stays as it was. A verdict that was aligned becomes:

| `alignmentVerdictByCurrentRule` | When |
|---|---|
| `"aligned"` | The scan was judged by the current rule, and its numbers pass it. |
| `"suspect"` | The numbers of the scan speak against it by the current rule: too few positions on the walls, or the floor too far off. |
| `"insufficientData"` | The scan was judged by an older rule, and its numbers cannot say whether it passes the current one. Nothing speaks against it, and nothing proves it. |

Trust `alignmentVerdictByCurrentRule`, not `alignmentVerdict`. Example: a room with `alignmentVerdict` `"aligned"`, `alignmentRuleVersion` 1, `alignmentVerdictByCurrentRule` `"suspect"`, and `alignmentCurrentRuleVersion` 2 was accepted when it was scanned and would not be accepted today. Treat it like a suspect room.

### `level-points.json`

Task 129 (F1 of the AR testing plan). Points the iPad measured on level surfaces of the room: tables, desks, counters,
sills, seats and shelves from 0.3 to 1.6 m above the floor. They come from ARKit's mesh of the room (its scene
reconstruction from the LiDAR), not from RoomPlan's boxes, so a reader can check whether a furniture box sits where the
real top is. Since task 142 the file also holds the level parts of the floor and the ceiling (below), and the vent list
after the scan reads those; nothing else in the app reads the file.

```
{"version":1,"savedAt":"2026-11-28T15:04:05Z","gridMeters":0.02,"points":[[1.235,-0.45,2.1],[1.255,-0.45,2.1]]}
```

| Key | Meaning |
|---|---|
| `version` | `1`. |
| `savedAt` | When the points were saved. |
| `gridMeters` | The grid the points were taken on: `0.02`, or the coarser one (`0.03` to `0.1`) of a room with more tops than the file holds at 2 cm. Left out when even 10 cm held too many and only every second (third, ...) point was kept: the points then lie farther apart than any grid, so measure their spacing, as for a file written before the key. Treat it as optional. |
| `points` | `[x, y, z]` in meters to the millimeter, `y` up, in the scan's frame (below). |
| `partsGridMeters` | Task 142: the grid of the two lists below, `0.2` (or `0.3` to `0.5` in a room with more than 4,000 points on either list at 0.2 m; past 0.5 only every second, third, ... point is kept). Absent when the mesh had no such part, and in files written before. |
| `floorParts` | Task 142: points of faces that point up within 10 degrees, from 10 cm under the floor to 1.2 m over it (the floor, a platform, a step, and tops of things too), one per surface per cell. |
| `ceilingParts` | Task 142: points of faces that point down within 10 degrees, at least 1.93 m over the floor (the ceiling, a lowered part of it, a soffit, a vault). |

**Which numbers.** The points are in the scan's frame, as they were measured, like the positions in `annotations.json`
and the CO2 sensor's spot: the frame of every position taken with the camera. `room-geometry.json` is in the room
model's numbers. The two are the same unless `scan-alignment.json` has `scanFrameOffset`. Then the model lies off the
scan's frame by it: turn a point of this file by `turnDegrees` about the vertical axis (through the origin), then shift
it by `shiftXMeters` and `shiftZMeters`, and it is in the numbers of `room-geometry.json`. Heights are the same in both.
Since task 133 the green CO2 spot is drawn on the model moved into the scan's frame, so to ask whether the green lies on
the real top, move the model's box by the offset first (the other way: from the model's numbers into the scan's frame).

How the points are taken: every face of the mesh that points up within 10 degrees is filled with the middles of the
2 cm cells of the floor plan (x and z on multiples of 2 cm, plus 1 cm) that lie inside it, at the face's height there;
a face too small for one gives its own middle, and a face too large to be furniture (a broken one) gives none. The
band of 0.3 to 1.6 m hangs from the floor the scan's own check measured (the floor found in `scan-alignment.json`, as
the CO2 guide's floor strip uses it), or from the lowest floor corner of `room-geometry.json` when that check found
no floor to trust. Points openly outside the room's walls (most directions from them meet no wall: seen through a door,
in the hall) and more than 0.5 m from them are left out; a desk between two partitions stays. The walls are the
model's, so the offset above is used for that test only. A cell keeps one point per surface: two points of
one cell less than 2 cm apart in height count as one, while a shelf over a desk keeps both. A room with more than
25,000 points at 2 cm is filled at 3 cm instead (then 4, 5, 6, 8 or 10 cm), and past 10 cm only every second (third,
and so on) point is kept, so a file never holds more than 25,000 points (under 600 kB); `gridMeters` says which
grid was used (and is left out after such thinning). The level parts of task 142 add at most 8,000 points (under 200 kB), so a file stays under 800 kB. A typical room with a few square meters of tops has 10,000 to 20,000 points, 200 to
400 kB.

When: right after the scan is saved, and again when the camera screen of the scan closes, if the iPad's place in the
room was held, its numbers are still the scan's own, and the newer points are at least as many (task 142: or the newer
parts more; each list is then kept from the take with more of it, and a take with parts and no points is written too). A short moment away
from the app (the screen locked, Control Center, a system question) makes the iPad check its place again before
anything is placed. The numbers stay the scan's own when every such check that passed found the floor within 1.5 cm
of the scan's and the walls within 2 cm and 0.3 degrees, and no correction moved the frame. A check that didn't
judge the floor, couldn't tell where the walls are, or couldn't tell their turn (it measured the shift alone), a floor
shift, or a correction counts as moved: the mesh could
then mix pieces from before and after, so the second take is skipped and the first one stays. A screen locked while
the scan was processed leaves the end of the scan without a file (its place isn't held yet) and the second take
writes it. RoomPlan makes no mesh while it scans, so at the end
of the scan the mesh holds only what the camera saw in the seconds after it; the second take, after the person looked
around on the Room Scanned screen, is the fuller one. A later visit of the room never writes the file. Missing in rooms
scanned before task 129, and when the iPad had no mesh (an iPad without LiDAR) or saw no level surface. A new scan of
the room replaces it.

### `room.usdz`, `captured-room.json`, `captured-room-data.json`

These are RoomPlan's own files, copied byte for byte. `room.usdz` is a 3D model that Quick Look and many 3D programs open. The two JSON files have Apple's own shapes, not shapes of this app, so they have no `schemaVersion` of this app. In the rare scan where RoomPlan gave a number that isn't finite, `captured-room.json` holds it as the text `"NaN"`, `"Infinity"` or `"-Infinity"`, so read it with a JSON reader that accepts those (Swift's `JSONDecoder` with `nonConformingFloatDecodingStrategy` set to them).

`room.usdz` holds the shape of the room only. It is in the same coordinate frame as `room-geometry.json`: every wall, door, window, and piece of furniture has the same pose in both.

Apple's strict checker (`usdchecker --arkit`) reports an error for these files, "Found material bindings but no MaterialBindingAPI applied". That comes from RoomPlan. The files open all the same.

## Provenance

Every sampler, vent, measurement, and reference point has a `provenance` with these five keys, so that what was observed, what a person entered, and what was estimated are never mixed up, and the optional keys after them when they apply.

| Key | Value | Meaning |
|---|---|---|
| `placementMethod` | `lidarRaycast` | Measured by aiming at a surface with the iPad's LiDAR. |
| | `visionProjection` | Found in the camera image and projected onto the scanned surface. |
| | `manualEntry` | Typed in by the user. |
| | `roomModelTap` | Placed on the saved 3D room model after the scan, without AR. Only as accurate as the room model. |
| | `fixture` | Demonstration data, not from a real room. |
| `classificationMethod` | `userConfirmed` | Found by the app, and the user chose the type. |
| | `aiSuggestedUserConfirmed` | The type was suggested by software and the user kept it. |
| | `userEntered` | Chosen by the user. |
| | `unclassified` | Not classified. |
| `detectionMethod` | `visionRectangle` | Suggested by automatic detection in the camera image (the rectangle search or the trained vent detector). |
| | `manual` | Added by the user. |
| | `notApplicable` | Detection does not apply. |
| `estimated` | `true` or `false` | Whether the value is an estimate. |
| `trackingQualityAtPlacement` | `normal`, `limited`, `notAvailable`, `unknown` | The quality of AR tracking when the position was taken. |
| `placedAfterRelocalization` | `true` or missing | `true` when the position was taken in AR on a later visit, in a session that was started from `world-map.arworldmap` after the app found the room again (task 53). The position is in the coordinate frame of the scan like every other. Missing for positions placed after the scan, typed in, or tapped on the room model. |
| `frameAlignment` | object or missing | Task 118. For a position taken with the camera after a position check: how the frame was lined up then. `correction` is `appliedAndKept` (the walls and the floor were measured and the frame moved onto the scan's frame), `appliedAndTakenBack` (the samples after it disagreed) or `none`; `shiftMeters` and `turnDegrees` are what the check measured (also when nothing was applied), `residualMeters` the median distance of the wall samples from their walls, `evidence` `strong` or `weak`, `reason` the app's own word (`weakEvidence`, `notNeeded`, `cannotTell`, `outsideTheLimits`, `samplesDisagreed`, ...). Missing for positions placed right after the scan, typed in, or tapped on the room model. On a later visit the saved map can land about 10 cm off, and a position check alone only catches more than that. |
| `inTheScansFrame` | `true` or missing | Task 133. Only in a room whose scan-alignment.json has `scanFrameOffset`, on a position placed on the room model (`roomModelTap`, or `manualEntry` with a `suggestion`): it is in the scan's frame, like every other position. Such a position from an older build was on room-geometry.json's numbers; the app moved it and set this. Missing everywhere else. |
| `markedDuringScan` | `true` or missing | `true` for a vent whose outline the person tapped during the scan, saved from the group "Marked during the scan" (task 66). Missing otherwise. |
| `detectedBy` | object or missing | For a vent saved from a candidate (bug hunt 7): `source` (`rectangle` for the rectangle search, `detector` for the vent model), `boxSource` (for the vent model, `rectangle` when its box took a rectangle's corners, `detectorPlane` when it was laid on a plane at its center; missing for the rectangle search) and `candidateID` (the candidate in hvac-candidates.json and the answers), and since task 115 `broughtUpByTaps` (`true` when the vent was saved from a candidate whose outline the person's repeated taps on its spot brought up during a scan, whether it was then kept with a tap or saved later from the list; missing otherwise). Missing for a vent placed by hand and in files written before. `detectionMethod` stays `visionRectangle` for both searches. |
| `facing` (samplers, optional) | `suggested`, `suggestedThenTurnedByUser`, `setByUser` | Who chose the way the sampler faces. The facing itself is in `transform`: its third column (local +Z) is the front, turned about the vertical axis. When `facing` is present the facing is set, even if the transform has no rotation (it then faces +Z). |
| `suggestion` (samplers, optional) | `guidanceName`, `guidanceVersion`, `relaxedPrinciples`, `suggestedByAppConfirmedByUser`, `offsetFromSuggestedSpot` | Present when the sampler was placed within 0.10 m of a spot the app suggested (docs/PLACEMENT-GUIDANCE.md): the guidance and its version, the numbers of the rules relaxed for that spot (only those it breaks, from task 96), and that the app suggested it and the person confirmed it. Its `placementMethod` says how it was really placed (`roomModelTap` from task 96; `manualEntry` before). `offsetFromSuggestedSpot` (x, y, z in meters, from task 96's review) is how far the sampler stands from the suggested spot, added up over every move; missing in older files. Once the moves add up to more than 0.10 m from the spot, this record goes, and a suggested `facing` with it. |

Three related values are not inside `provenance`:

- `detectionMethod` and `detectionConfidence` of a vent are keys of the vent itself. The vent's own `detectionMethod` has other values than the one in `provenance`: `visionAutomatic` and `manual`.
- `derivedMetrics.provenance` of a sampler is always `derived`.
- `provenance.method` of an airflow estimate is `qualitativeJetAndDraw` (`qualitativeFanAndDraw` in files written by task 50 to 73, `qualitativePotentialField` in files written before task 50), with `estimated` true and `measured` false.

The README explains the same words as a list.

## Position accuracy

The README has a section "POSITION ACCURACY" that says how far a position can be trusted, with the numbers the app works with, and a section "SCAN ALIGNMENT" about the check. The text and the numbers are kept in `docs/AR-SESSION-RULES.md`. Read them there. In short: positions are estimates from LiDAR raycasts, not survey measurements, and `scan-alignment.json` says for each room whether they line up with the room model.

## The 3D model exports

Both write one `.usdz` file per room and nothing else, and hand the files to the share sheet. No ZIP.

| | Export 3D Models Only | Export 3D Models With Samplers and Vents |
|---|---|---|
| File name | `<ProjectName>-<room-folder>.usdz` | `<ProjectName>-<room-folder>-annotated.usdz` |
| Example | `Engineering214-room-214.usdz` | `Engineering214-room-214-annotated.usdz` |
| What it is | `room.usdz` as RoomPlan wrote it, byte for byte. | A file the app draws from `room-geometry.json` and the annotations. In a room with `scanFrameOffset` the model is drawn moved into the scan's frame, where the samplers and vents are (task 133). |
| Which rooms | Rooms that have a `room.usdz`. | Rooms that have a scan or anything placed in them, also without a `room.usdz`. |

The names are made by the same rules as the ZIP name and the room folder name. Rooms that are left out are named on the screen. When no room has anything to export, the app says so and offers nothing to share.

### What the file with samplers and vents holds

It is in the coordinate frame of the room scan, in meters, +Y up. Nothing is moved to look better, with two exceptions, both drawn as the 3D review of the app draws them and stated in the file: the samplers (below) and the vents.

| Group in the file | What is drawn |
|---|---|
| `Structure` | Walls and floor as flat rectangles. Walls are see-through, so the inside can be seen from outside. Doors and windows with frame, leaf, and glass. Plain openings as thin see-through panels. |
| `Furniture` | The objects of the scan as boxes of their size. |
| `Samplers` | Each sampler: a small red ball at the recorded position, and a model of the device. |
| `Vents` | Each vent as a plate of its recorded size, colored by type, drawn as the 3D review draws it (task b111, fix round 2): within 15 cm of a wall, the floor or the ceiling and facing within 45 degrees of it, it lies flat on that surface, or, for a vent saved with `plateTiltDegrees`, it is tilted to face its measured `surfaceNormal` with its back edge on the surface. A vent on no surface is drawn at its recorded pose. A hand-placed vent whose recorded pose leans is drawn flat. The attribute `poseIs` says which; the recorded pose itself is in `annotations.json`. |
| `ReferencePoints` | Balls at the recorded positions. |
| `Measurements` | A thin rod between the two recorded ends. |

Airflow and photos are not in the file.

**What is measured and what is an illustration.** Positions and vent sizes are measured. The shapes of samplers and furniture are illustrations, and so are the poles under raised samplers. The file says this in its `doc` text and on the parts themselves.

**Samplers.** The model is drawn at true scale from the parts the app knows of the device, with simplified shapes. It stands where the 3D review of the app draws it, by the same rule: with its air intake at the recorded position, or, when it would then reach into the table or floor under it, standing on that surface. The recorded position itself is never changed, and the red ball shows it. A sampler that stands on a tripod gets a thin pole down to what is under it. A sampler hung on a wall (saved facing out of a wall or the side of furniture that is at most 10 cm behind its back) has no stand and no pole: it is drawn with its back against the wall, moved at most those 10 cm along the wall's normal, and `standsOn` names the wall (since the review of task 105; before, it was drawn as if on a tripod). A sampler of a type the app has no model of gets a plain orange ball.

**Doors and windows.** They are drawn as the 3D review draws them: a closed door closed, an open door with its leaf swung open by 80 degrees, a partly open one by 30, and every window with its pane filled in a soft blue (`#8DB6DC`, 85 percent opaque): a closed window (or one that doesn't open) with the pane flat in the wall (task b108), an open one as a double hung window, the most common kind in the US (task 106): two sashes in the same blue glass, each half the opening's height with thin rails around it in the frame's paint and no cross of bars, the upper sash at the top on the outer side and the lower sash on the room side raised in front of it, so the bottom of the opening is a clear gap, half the height between the frame's top and bottom bars for an open window and a fifth for a partly open one. Nothing of it reaches past the frame or out of the opening's depth on either face, so an open window still reads as a window and never as a hole in the wall (task b111 tilted one pane in from its bottom, task 103 made that 18 and 8 degrees, task 106 replaced the tilt with the raised sash). The scan can't tell what kind of window it is, so every window is drawn this way. The gap is the drawing's, the same for every window, and never a measurement of how far a window is open: `openGapShare` (0.5, 0.2 or 0) says which drawing was used, and the state itself is in `opening-states.csv`. Files exported before task 106 carry `paneTiltDegrees` (18, 8 or 0) instead. A state that is not known is drawn closed. Each one carries its name. Which edge is the hinge and which way a door swings are guesses.

**Text in the file.** Names of parts are made by the app ("Sampler_1", "Vent_2"). What a user typed, such as the ID of a sampler, is in `displayName` and in the attributes, never in a name.

Attributes are written as `custom string indoorAirMapper:<name>`:

| On | Attributes |
|---|---|
| A sampler | `samplerID`, `samplerType`, `positionIs` ("recorded"), `modelIs`, `stance` (`standingOnSurface`, `onStand`, `free`, `aboveSurface`: a type that cannot go on a tripod, stored above the surface, drawn where stored without a pole; `onWall`: hung on a wall, see above), `standsOn`, `facingIs`, `markedHeightAboveFloorMeters`, `drawnIntakeHeightAboveFloorMeters` |
| The pole of a sampler | `poleIs` ("illustration, not recorded") |
| A vent | `ventID`, `type`, `detectionMethod`, `sizeIs` ("recorded", or "stand-in, no size was recorded" for a vent without a size, which is drawn 0.30 m wide), `poseIs` ("flat on its wall", "flat on its floor", "flat on its ceiling", "tilted on its wall as the scan measured it" and so on, or "recorded" for a vent on no surface), `plateTiltDegrees` (only when the plate is drawn tilted, task b111) |
| A door or window | `kind`, `surfaceID`, `widthMeters`, `heightMeters`, `state`, `stateIs`, `leafAngleDegrees` or `openGapShare`, `hingeAndSwingAre` |
| A wall, floor, or opening | `kind`, `widthMeters`, `heightMeters` |
| A piece of furniture | `category` |
| A reference point | `label` |
| A measurement | `distanceMeters`, `label` |

The file as a whole has `customLayerData` with `creator`, `appVersion`, `exportedAt`, `roomID`, `roomName`, `coordinateUnits`, `coordinateSystem`, `roomSource`, and `samplerAndFurnitureShapes`.

The file passes Apple's checker, also its check for AR (`usdchecker --arkit`).
