# The trained vent detector in Indoor Air Mapper

Task 59. Indoor Air Mapper (published as PhotographAir) is a university research app. Next to the rectangle search, it can use a vent detector trained on the owner's own pictures. From build 55 the detector is on by default, by the owner's decision (task 60); Settings, Diagnostics, "Trained vent detector" turns it off. Diagnostics, "Trying out", has among its switches "Show vent outlines during the scan" and "Trained vent detector"; Settings, "Research pictures", has "Save scan pictures" (design batch E). All three are on by default and kept across launches. A stored setting without the key of a switch reads it as on. Diagnostics is the last row of Settings in every build.

## What the model is

Task 80 (2026-11-24) replaced the model. The app now carries `IndoorAirMapper/Resources/VentDetectorRFDETR.mlmodelc`, RF-DETR Nano (Roboflow, Apache 2.0), converted with Roboflow's own Core ML exporter (rfdetr 1.12.1, coremltools 9.0, half precision) and compiled ahead with `xcrun coremlcompiler`, so the app build (here or on the Mac Studio) has no model step. The model that ships was trained on every checked public photo and every Team Canada site (20 epochs); the held-out numbers below come from models trained the same way with one site left out.

- Size: about 54 MB as a package (the six-shape model was 7.2 MB).
- Input: the camera picture turned upright and shrunk to 384 by 384, red, green and blue normalized with ImageNet's mean and spread. Output: 300 boxes (centre x, centre y, width, height as fractions of the upright picture) and a score per class; one class, a vent, so the candidate's shape is `rectangle`.
- How it was trained: OWLv2 (Google, Apache 2.0) suggested boxes on public photos (Open Images, CC BY 2.0, and COCO, permissive licenses only), Florence-2 (MIT) gave a second opinion, and every kept box was checked by eye; plus the Team Canada iPad frames turned upright. The owner's rooms, Trinity, and ARKitScenes are test pictures only, never trained on. Experiments and numbers: `vent-detection-data/experiments/2026-11-23-*` and `2026-11-24-*` (outside the repository), and the ledger.
- Held-out buildings (each Team Canada site left out of training in turn, 69 vents, the first round of 2026-11-23, confidence 0.5): 36 found against 18 for the six-shape model, 13 wrong boxes against 119. At 0.3: 47 found, 25 wrong.
- Cutoff (`HVACDetectorSettings.minimumConfidence`): 0.5, the lowest whose wrong boxes stay at or under 6 per 100 validation pictures (the rule was written before scoring). On the shipping model's 222 validation pictures: 97 of 133 vents found, 5.4 wrong boxes per 100 pictures. Its points run from none at 0.5 to all 20 at 0.75, where wrong boxes fall under 1 per 100 (0.9). Never chosen on the test buildings.
- ARKitScenes, 100 homes never trained on (2,294 pictures, 51 vents checked by eye; Apple's research-only license, a test only): the six-shape model 12 found, 9.1 wrong boxes per 100 pictures; the shipping model at 0.5: 28 found, 3.1 wrong. The key holds only vents some model or OWLv2 suggested, so "found" is a little generous for every model alike.
- The picture shrink must be the plain bilinear one of training, with no smoothing: a smoothed shrink found 14 of 25 Toronto vents against 18 (`RFDETRVentModel.fillInput`, tested against PyTorch's own numbers). The app's Swift code, run on the Toronto test pictures upright and laid on their side, found the same 18 of 25 as PyTorch, at about 21 ms a picture on the Mac.
- The model sees the picture upright: `HVACFrameAnalysis` passes the same upright choice the thumbnails use (`HVACThumbnailOrientation`), and each box is turned back into the camera picture as taken (`RFDETRVentModel.sensorRect`), where ARKit's points are.
- The six-shape Create ML model below (task 59 to build 92) is history: its notes stay for reference.

## The six-shape model (builds 54 to 92)

- `IndoorAirMapper/Resources/VentDetector.mlmodel` is a Create ML object detector trained by transfer learning on Vision's object print (revision 1). The bundled model's metadata records 1,000 iterations and Create ML 26.7.0. Xcode compiles it into the app as `VentDetector.mlmodelc`.
- Size: 7.2 MB as a file, 7.4 MB compiled in the app, about 6.0 MB compressed. The app's download grows by about 6 MB, its size on the iPad by about 7.4 MB.
- Input: a color picture of 299 by 299. Output: boxes with one of six labels, which are the candidate's shape: `square` (square ceiling diffuser), `round` (round diffuser), `slot` (slot diffuser), `floor` (floor register), `wall` (wall grille), `fan` (bathroom fan).
- It needs iOS 14 (Core ML specification 5). The app needs iPadOS 18, so every supported iPad runs it.
- From build 59 the file is the fourth model, `six-v4.mlmodel` of spike createml-2 round 4 (SHA-256 `85406be4426a94a2a6aeef2166ffbdfdeb6ba96c91aa14786d396c801b4c79e3`, 7,246,261 bytes). It was trained on all 552 boxed synthetic pictures after every box was checked by eye (spike box-audit, 39 of 513 pictures corrected). Held out (schools, hotels, bedrooms; the 54 pictures no earlier model saw): 37 of 67 found against 35 for six-v2, false boxes 0.02 against 0.09 per picture. On the owner's real scan frames (a test set only, never trained on): 26 of 73 sightings at IoU 0.5 against 18, false boxes 0.14 against 0.27 per frame; the drum-kit baseboard register is still found in 1 frame of 18. Same input and classes, so the app code did not change. The third model (six-v3, round 3) was measured and not shipped: no gain.
- From build 57 to 58 the file was the second model, `six-v2.mlmodel` of spike createml-2, unchanged (SHA-256 `628604fe37d3559e0766c546acf3e29969e0fd85fdd1dcb12e4a6dc1d456cef9`, 7,246,261 bytes). Builds 54 to 56 carried the first model, `six-tl-500.mlmodel` (SHA-256 `932ff8276b5528412f5c353140424fa43b636285d5b82e435690ada5f61f3ce8`). Same input, same six classes, so the app code did not change.

## License

Since build 93 the app ships `VentDetectorRFDETR.mlmodelc`: RF-DETR Nano (Roboflow), whose code and starting weights are under the Apache License 2.0, trained further by the project. Its training pictures were public photos under permissive licenses (Open Images, CC BY 2.0, and COCO) and the Team Canada iPad frames; the owner's rooms, Trinity and ARKitScenes were test pictures only, never trained on (see the top of this page). The file holds no picture. The people check of Check Pictures ships `PersonDetectorRFDETR.mlmodelc`, RF-DETR Nano with its standard COCO weights (Apache 2.0). Settings > Acknowledgements credits both RF-DETR models and the CC BY photos, and the app ships RF-DETR's own license file (`RF-DETR-LICENSE.txt`) beside CAiMIRA's (the owner's choice on REV-8, task 93).

Until build 92 the file was a Create ML model trained by the project on the owner's own synthetic pictures, with no third-party model, weights or pictures in it; that is what the sections below describe.

## What it was trained on (the Create ML models, until build 92)

The owner's synthetic set: rendered pictures of rooms with vents, boxed by eye (boxes.json of the spikes). The pictures and boxes are not in the repository or the app.

### The second model, six-v2 (build 57 and later)

Trained on all 368 boxed pictures of the set as of 2026-10-11 10:33 (414 vents boxed: square 93, wall grille 69, round 63, slot 61, floor register 50, bathroom fan 15, other 63; 351 boxes of the six shapes went into the training, "other" and duct boxes left out), 1000 iterations of Create ML transfer learning, no held-out side in the shipped run, 1465 s on the M1. The number of iterations was chosen on two held-out splits by room kind:

- **r1, schools, hotels and bedrooms held out (117 pictures, 130 vents):** found at IoU 0.5 the first model 62, six-v2 82; false boxes per picture 0.14 against 0.15; the right label on 79 of 80 found.
- **r2, homes held out (115 pictures, 106 vents):** first model 68 (it had trained on 49 of these pictures), six-v2 81; false 0.02 against 0.10. On the 66 home pictures nobody trained on: 31 against 46.
- Where it gains: wall grilles (r1 9 to 17), floor registers (5 to 13), slots (7 to 10). Fans are its weakest label (few in the set).
- **The owner's 77 real crops at confidence 0.5:** vent crops with a box 8 of 15 to 11 of 15; junk crops with a box 15 of 52 to 10 of 52; framed pictures 4 of 7 to 0 of 7.
- Still untested on real camera frames of the iPad. Numbers: spike-createml-2-report.md.

### The first model, six-tl-500 (builds 54 to 56)

The set then: 144 pictures, 158 vents.

- **Split r1, the shipped model of build 54:** schools, hotels, and bedrooms held out. Trained on 101 pictures with 98 vents of the six shapes (square 30, round 25, slot 15, floor 13, wall 10, fan 5). Every picture of a room kind is on one side only.
- **Held-out pictures (both splits of the spike, 92 pictures, 85 vents, confidence 0.5, the one-class model of the same recipe):** 63 found at IoU 0.5, against 24 by the rectangle search, with 0.27 false boxes per picture (the rectangle search: 5.7). Round diffusers 17 of 21 (rectangle search 5). The six-class model finds as many on split r1 (29 of 43) with fewer false boxes, and the right label on 25 of the 29.
- **The owner's 77 real crops:** at confidence 0.5 it fires on 9 of 15 vent crops and on 20 of 52 junk crops (a ring light, round smoke detectors, outlets, blinds, framed pictures). The crops are cut-outs, not camera frames, so this is a weak test, but the gap between synthetic and real pictures is open.
- **Speed on the Mac (M1):** 8 ms per picture through Vision. Not measured on an iPad.

All numbers: spike-createml-report.md.

## On by default, with a caution

Until task 60 it was off by default. From build 55 it is on, by the owner's decision. Training used synthetic pictures only, and the real camera measurements above come from the owner's rooms. Accuracy in other buildings still needs to be measured. Watch what it outlines in real rooms, and turn it off in Diagnostics if it outlines junk. Its boxes are only candidates: the scorer judges them as every candidate. (Until build 87 the look of MobileCLIP judged them too; from build 88 the app no longer carries that model, docs/MOBILECLIP.md.) Since task 60 the detector's best confidence for a candidate adds points of its own, by degree: none at 0.5, 20 at 0.75 or more since task 80 (0.9 until then), a straight line between (`HVACDetectorSettings.confidenceForAllPoints`). It never takes points away: a candidate it never saw, such as a wall grille it misses, loses nothing.

## What the app does with it

When the switch is on (the default from build 55):

- The model is loaded once, the first time a frame is analyzed, off the main thread (`VentDetectorModel`). A model that does not load is recorded once in the flight recorder (`vent detector model unavailable: ...`), and the scan's own line says `ventModel=unavailable` (task 96's review, M2). The rectangle search still runs, but by itself it outlines and offers nothing (task 85, task 89), so that scan outlines nothing new; no screen says why.
- On every frame the rectangle search takes, the model runs once on the picture turned upright and shrunk to 384 by 384 (task 80; until build 92 a `VNCoreMLRequest` on the six-shape model, stretched to 299 by 299).
- Boxes at confidence 0.5 or more are kept (`HVACDetectorSettings`). Each box becomes a candidate (task 65): when a rectangle of the rectangle search lies inside the box (all four corners, at least 0.6 of its area), the box takes the corners of that rectangle and goes through the four corner raycasts like a rectangle (`boxSource` `rectangle`). Otherwise the box is raycast once, at its center, and laid on the plane of that hit with the size it has in the picture at that depth (`boxSource` `detectorPlane`), so no corner can land on another surface. It also has the shape of its label and the source `detector`.
- The drop on windows, doors, and openings and the drop by size (task 57) apply to its boxes too.
- The tracker joins a box with a rectangle of the same spot (task 36's rule). A candidate keeps the source of its first sighting, counts the detector's sightings (`seenByDetector`), and takes the label the detector gave most often as its shape.
- The flight recorder gets one line when detection stops: `vent detector scan frames=... found=... dropped=... ingested=... ms mean=... max=... modelLoadMs=...; rectangles ...`.
- The device self test `hvac` (debug builds), with `-selfTestVentDetector` to switch the detector on for the run (it is on by default; the argument matters only when it was switched off), prints one line per source: `hvac source=rectangle ...` and `hvac source=detector ... modelLoadMs=...`.
- `hvac-candidates.json` and the exported answers carry `shape`, `source`, `seenByDetector`, and since task 60 `detectorConfidence`, the best confidence of its boxes, and since task 65 `boxSource` (docs/EXPORT-FORMAT.md).
- Since task 91 a candidate in `hvac-candidates.json` brought back by the person (Bring Back on a dismissal or a Not a Vent) has `broughtBack: true`, and the list offers it at every opening whatever the vent model saw (`HVACCandidateOffer`). It is not a scan mark: how a tapped vent is saved doesn't change.
- Task 60: the detector's label feeds the vent type suggestion of the built-in rules: square, round, and slot suggest a supply diffuser; floor and wall a supply register on the floor and a return on a wall or the ceiling (by the label when the surface is not known); fan an exhaust. Without a label the rules go by the rectangle's sides, as before.

Task 60, the outlines during the scan follow the detector:

- A candidate is likely (the dashed outline of task 58) also when the detector saw it 2 or more times with a best confidence of 0.6 or more, whatever its sightings, as long as its score is medium or higher. Such a candidate is outlined while it is still being seen, before it is stable; the list after the scan offers the stable candidates, as before. The sure rule (the solid outline) is unchanged: it needs a high score and 12 sightings.
- The reasons of a candidate say "Seen by the vent detector" when the detector's points are among its three strongest. Since task 66 no user screen shows reasons: they are in Settings, Diagnostics, "Candidate reasons" (the candidates of the current room) and in the flight recorder (`candidate reasons candidate=.. level=.. reasons=..`).
- From build 88 (task b104) no candidate has a look, so the outlines during the scan follow the sure and likely rules on the sightings and the detector's confidence alone: sure is a high score and 12 sightings, likely a medium score and 4 sightings, or 2 detector sightings at 0.6. The two points below apply only to a candidate of a file of build 87 or before that still carries a look.
- Task 67 (review C: the owner's drum pedals were a floor register to the detector 26 times at 0.98, with a look of 0.16): when a candidate's picture has a look (MobileCLIP), a likely outline needs a look of 0.5 or more, the detector's 2-sightings rule too, and the detector's points do not count under a look of 0.3. Without a look all is as before.
- Task 77 (the owner's Frog scan: a plain return grille above a TV, seen by the detector 23 times at 0.95, look 0.35, was never outlined): a middling look, from 0.3 (`minimumLookForPoints`) up to 0.5, counts as looking like enough when the detector is sure of the candidate: a best confidence of 0.9 or more and at least 10 detector sightings (`HVACLikelyCandidateConstants.middlingLookMinimumDetector...`). The sure and the likely rule share this `looksLikeEnough`; the sure rule's 8 sightings still apply. Under a look of 0.3 nothing changes (a wooden floor read as a vent at 0.99, 60 times, had a look of 0.08). Nothing on any screen changes.
- Task 85 (Eli's scan with build 96, 2026-11-24: a poster and a framed picture were outlined, seen 26 and 8 times by the rectangle search and never by the vent model): without a look, a candidate is outlined during the scan only when the vent model saw it at least 2 times (`HVACLikelyCandidateConstants.minimumModelSightingsForOutline`, `HVACLikelyCandidateRule.modelAgrees`), for the sure and the likely rule alike. The look did this job until build 88 and nothing had taken its place, so any rectangle seen 4 times was outlined. Since task 89 rectangle-only candidates no longer reach the list after the scan either (Possible Vents offers what the vent model saw at least twice, what was tapped, and what was brought back, `HVACCandidateOffer`). With the vent model switched off, or when it failed to load, nothing new is outlined or offered (task 96's review, M2, took back a change that brought the rectangle search back for a model that failed to load). The same scan's third outline, a gridded wooden ceiling light, was the vent model's own mistake (21 sightings at 0.885; the model in PyTorch gives 0.85 to 0.87 on the scan's saved pictures, so the app runs it correctly).
- The self test `scanOverlay` prints `scanOverlay overlay=on outlinedBySource detector=.. rectanglesOnly=..` per run; `hvac` prints `hvac detectorPoints candidates=.. seenByDetector=.. given=.. total=.. max=..`.

## The audit of build 97 (task 96)

The code audit's vent items, fixed on task 96's branch, and the fixes of its independent review (task-96-review.md).

- Settling a row settles what the list folded into it (VENT-7, review M1): Vent, Not a Vent and the X also settle the other parts of a register joined from parts, a second sighting of it within 25 cm, and the tile around it, but never a kept row of its own or a tapped vent. The pipeline works these out while the row is still listed (`HVACCandidateSelection.settle`): with the row gone the selection keeps its parts as rows of their own.
- Bring Back and deleting a vent (VENT-14, N4, review L8) let go of every spot suppressed for that thing: the row's spot, the tracker's own mean of a joined register, and each of its parts (`HVACCandidateTracker.isPart`: in the row's plane within half its longer side, facing its way, no larger than it). The room's other saved vents stay away.
- The camera screen (PIPE-7, review L4) outlines what the scan outlines: what the vent model saw at least twice (or, in an older file, what looks like a vent), what was tapped, and what was brought back, as the list offers it (`VentHighlightPlanner.outlinable`).
- One picture, one sighting (PIPE-8): a vent model box that takes a rectangle's corners stands for that rectangle, which is left out, so a vent both searches see counts once per picture. A candidate needs about twice the pictures it needed before to be stable or sure.
- The picture's own rays (PIPE-3): corners and center are cast along the rays of the picture that was analyzed (`candidateRaycast(origin:direction:)`), and a picture whose result comes back more than 1 s after it was taken is not placed (`HVACPipelinePolicy.isResultTooOld`).
- Lost pictures (PIPE-4): a picture whose search throws or runs out of time is lost on its own; only 3 in a row stop the search (`HVACDetectionFailures`).
- A list that can't be read (PIPE-6): when hvac-candidates.json exists but can't be read, the search doesn't start, so nothing writes over it, and the screen says the list of possible vents couldn't be read (review L1).
- The score (VENT-10, review L5): a facing measured as a plane (`trustedFacing`) counts as a wall's up to the room rules' 35 degrees, so a grille kept on its wall at a lean of 20 degrees is scored there; a facing of center hits keeps the old limit (0.3 up), since floor registers read 0.37 to 0.66 there. VENT-11: the steadiness points follow the tracker's one way stable status, so a stable candidate whose sightings drift a little keeps them. Every listed row is stable, so these 15 points no longer tell listed rows apart.
- Floor registers (VENT-12, VENT-13): within 15 cm of the floor the rule for doors, windows and openings is left to the floor rules, so a floor register at the foot of a door stays. At floor height and more than 15 cm from every wall, a candidate with grille structure or 2 vent model sightings is not taken for the furniture box over it (a register under a table). Within 15 cm of a wall, task 67's furniture rule decides as before (the return behind the futon).
- A tapped vent wins over an older rejection at its place (VENT-15).
- The answers file (VENT-16, review M3): entries are read one by one, so a word of a newer build costs that entry only, and the next write puts it back unchanged in its place (`HVACAnswerLog.unreadEntries`). A file of a newer build is refused for writes as for reads and stays where it is; only a damaged file is moved aside (`hvac-answers-unreadable-<date>.json`) and a new one started.
- The marks file (VENT-17): a file that can't be read is never written over; the marks stay in memory that launch.

## A tapped outline (tasks 58, 60, 66)

A tap inside an outline during the scan keeps that vent: the mark is stored at once (`hvac-scan-marks.json` in the room folder, not exported). After the scan the marked vents are the first group of the candidate list, "Marked during the scan (N)", each with its picture, its place and size, and the three answers of the type question (does air come out of it, or go in: Air comes out, Air goes in, Not sure). One tap saves the vent as confirmed, with `markedDuringScan` in its provenance. Since design batch A the tap during the scan also opens a small chooser over the camera picture near the outline, with the same three tiles and a close X; the scan keeps running underneath. A tile stores the answer with the mark (`answer` in `hvac-scan-marks.json`, left out when not given), and the group after the scan shows it already set, with one tap on Vent to save it or on another tile to change it. Marks without an answer ask with the suggested tile preselected. The vent list shows no confidence word; its buttons are Vent, Not a Vent and Show in Room, and the rows the app is unsure of are folded under "Others (N)". The X on an outline dismisses the candidate (listed under "Dismissed during the scan", from where "Bring Back" offers it again; the answer says `answeredDuringScan`).

Task b85 (the owner, 2026-11-06: "if someone confirmed that there was a vent during the initial scan don't even ask about it, just take it as it was"): a marked vent is no longer asked about after the scan. As soon as the candidate list loads (on the scan-finished screen, or the Possible Vents list later) and the room's alignment allows placing, each marked vent is saved as it was (`HVACScanMarks.keptAsTheyWere`): the answer given in the chooser during the scan sets its type (Air comes out: supply; Air goes in: return, or exhaust for a fan; Not sure: unknown), and without an answer the type stays unknown, the air question waiting in the Vents tab of Review in 3D. The guess (`VentAirAnswerRule.likely`) is never stored as an answer. While placing is not allowed the marks wait under "Marked during the scan" with their picture and place only, no question. The scan-finished screen no longer says "Looking for vents" with a spinner: it lists the other candidates under "Possible Vents (N)" with the rows of the Possible Vents list (Vent, Not a Vent, Show in Room, "Others (N)" folded), filled in as the search finds them, and says nothing when there are none (`ScanCompletionVents`). "Place Samplers and Vents" stays its big button, usable at any time.

Task b107 (the owner, 2026-11-18: "someone might see that and be confused ... the first time there is a box, have an arrow pointing toward [it]"; and "Vents Found (4) ... does not mean that we have four vents found"):

- The first box of a scan on this iPad gets a small callout beside it with an arrow at it: "Boxes show possible vents. Tap one if it's a vent." (`VentBoxHintText`, an `AppMessage` of kind information). It goes with a tap on any box or its X, or once it was on the screen for 8 seconds in all; only the time on the screen counts, so a glimpse during a quick sweep doesn't use it up (fix round 1). It never shows again on this iPad once it was on the screen for 2 seconds, or a box was tapped while it showed (the stored flag `ventBoxHintShown`). In debug builds `-resetVentBoxHint` forgets the flag; the overlay harness shows the hint only with that argument or `-ventBoxHintStored` (which reads the flag), so other UI tests never see it. It sits under the box, else above, right or left (`VentBoxHintLayout`), keeps its side while that still fits, and is never over the box, its X, the screen's own bars, or (while there is room) another box. It follows the box as the camera moves. Where it can't fit beside its box it sits beside another box drawn where it fits, or isn't drawn that moment. The rules are `VentBoxHint`; the view is `VentBoxHintCallout`, shown over the scan and in the overlay harness.
- The list has one name everywhere: "Possible Vents" (`HVACCandidateText.title`; the room screen's row, the camera screen's tool, the list's title with its count, the list's warning and its 3D view's VoiceOver label). "Others (N)" stays the folded group, "Is This a Vent?" and the Vent and Not a Vent buttons stay.
- The scan-finished screen shows "Vents Kept" with the number of vents kept for this scan (`ScanCompletionVents.keptCount`): every vent saved from a candidate after the scan ended (tapped during the scan, or saved with Vent or from Show in Room on that screen; not one placed by hand), plus the vents tapped during the scan that wait while placing waits for the room's check. It sits above "Possible Vents (N)", only above zero, and changes as the person taps Vent. When a new capture replaces a scan, the marks of the scan before that were never saved go with its other files (`HVACScanMarks.ofCapture`).

## A tilted vent (task b111)

The scan measures which way each candidate faces: the plane through the four corner hits of its rectangle (`WorldRectangleEstimator`), or, for a detector box without a rectangle, the surface the center hit lands on, or, since task 87, the plane the depth inside the box shows; the tracker averages it over the sightings. The room rules keep that facing for a vent on a wall or the ceiling when it is within 35 degrees of that surface, and lay a vent within 15 cm of the floor flat (its wall's or the floor's facing), except a slanted face low on a wall measured at its corners (task b115, below). It is saved as the vent's `surfaceNormal` and pose, the same measurement the direction control's "From the measurement" uses.

Fix round 1 (the owner wants vents to just work, and a flat grille drawn tilted would look wrong): only a facing
measured as a plane through four corners counts. A detector box laid on its single center hit can read the louvers, so
the tracker counts those sightings (`centerHitSightings` in `hvac-candidates.json`, written whenever the detector said
where its boxes came from, 0 included), and a candidate with any of them, or an older file that doesn't say, is saved
flat. The rectangle search's own candidates, and detector boxes that took a rectangle's corners, are measured at their
corners (`HVACCandidate.isMeasuredAtItsCorners`). Task b115, fix round 1: a candidate with at least 3 four-corner
sightings takes its tilt from their own mean facing, its center hits left out (`HVACCandidate.trustedFacing`).

When a vent the scan found is saved, its facing was measured at its corners, and it leans more than 15 degrees from the wall, floor or ceiling of the room model it lies on (`VentSurfaceSnap`), the lean is saved as `plateTiltDegrees`, rounded to whole degrees. Review in 3D then draws its plate tilted that way (with its back edge on the surface, no "Shown flat" note), the direction control is built on the tilted plate ("Straight out" is out of the slanted grate), and the airflow estimate leaves it along its measured facing as before. A vent placed by hand never gets a tilt, and moving a vent with Move drops it; a turn in its plane or a typed position keeps it. The plate faces its measured `surfaceNormal` against today's room model, and is drawn flat when that no longer leans more than 15 degrees (a new scan turned the wall; fix round 2). The annotated USD export draws every vent the same way (fix round 2). There is no control for it on any screen.

## A slanted vent low on a wall (task b115)

Some supplies sit in a box at the foot of a wall (a kick box, a heater cover) with the grille on the box's front face, which slants back toward the wall: the face points into the room and partly up. Before this task the room rules laid every vent within 15 cm of the floor flat on the floor or flat on the wall, and a vent within 25 cm of the floor and 20 cm of a wall that faced partly up was called a floor register (task 65), so such a vent was saved lying flat on the floor.

Now a candidate is a slanted face low on a wall (`SlantedWallFootVent`) when all of these hold:

| Test | Number |
|---|---|
| Its facing is a plane fit through four corners: the mean of its four-corner sightings, center hits left out, when it has at least 3 of them (fix round 1) and they agree, on average within 15 degrees of their mean (fix round 2, `HVACCandidate.cornerFacing`) | 3 four-corner sightings, a plain minimum, not tuned to any room; b111's 15 degrees |
| Its center is near the floor and near a wall | within 25 cm of the floor and 20 cm of the wall (task 65's reach) |
| Its facing's level part points into the room from that wall, on the side the vent is on | within 35 degrees (`roomSurfaceFacingDegrees`) |
| It leans up from level, and from straight up, by more than b111's flat limit | more than 15 degrees each, in whole degrees |
| The grille as measured lies wholly in the room | no corner behind the wall or under the floor |

The last test keeps a grille flush with its wall that reads a lean (the return behind a futon of task 67 read 19.5 degrees up 2 mm off its wall) and a register lying on the floor from being taken for a slanted face: a face that really slants out of a wall stands in front of it. The only new number is fix round 1's minimum of 3 four-corner sightings.

Such a candidate stays on that wall with its measured facing (rule 3b of `HVACCandidateRoomRules`, before task 65's floor register). When it is saved its lean from the wall is its `plateTiltDegrees` (b111), and `VentSurfaceSnap` lays it on that wall's foot, however far up it faces, so Review in 3D and the annotated USD export draw it tilted with its back edge on the wall (`poseIs` "tilted on its wall as the scan measured it"). The direction control is built on the slanted plate, and the airflow leaves it along its measured facing. The plate is drawn on the wall, as b111 draws every vent on its surface; the position the scan measured (the box's face can stand some centimeters out from the wall) stays in annotations.json, in the vent's recorded pose. The list scores it as before (within 15 cm of the floor it gets the floor register's points and "Floor" in the list), so its place in the list does not change.

Fix round 1 (the controller's ruling: one center hit must not throw away a vent's four-corner readings). The tracker keeps a second mean facing, of the four-corner sightings only (the rectangle search's own, and detector boxes that took a rectangle's corners), with their count: `cornerNormal` and `cornerSightings` in `hvac-candidates.json`, written only when there was at least one such sighting. The candidate's `normal` stays the mean of every sighting, as before. With at least 3 four-corner sightings, that facing decides this rule (center hits ignored) and is the facing a wall, ceiling or slanted vent is kept and saved with, so b111's `plateTiltDegrees` and the drawn plate both follow it. Which wall or ceiling a vent is on is still decided by the mean of every sighting. With fewer than 3, or in a file written before, all is as before (one center hit and the facing is not trusted).

Fix round 2 (the independent review). A slanted face is one rigid plane, so every view of it reads the same facing; a flat register lying against a wall whose far corners catch the wall (review C's Testtttt register, 0.012 m from its wall and reading half up) reads a different lean from every place the camera stood. So the tracker also keeps how well the four-corner sightings agree, `cornerAgreement` in `hvac-candidates.json` (the length of the mean of their unit normals: 1 when all read the same), and their facing counts only when they agree on average within b111's 15 degrees of their mean. A file without it (written before) never gets this rule, and b111's tilt is as before. Also:

- b111's tilt is taken only from that trusted facing itself (`HVACCandidate.facesItsTrustedFacing`): a candidate whose facing is still the mean of every sighting, center hits in it, gets none. A candidate with at least 3 four-corner sightings that disagree gets no tilt either, even with no center hit (stricter than b111).
- A wall or ceiling vent keeps its four-corner facing only when the room rules on that facing keep it on the same surface (within 35 degrees of it); otherwise it keeps the mean of every sighting, as before. So the list, rebuilt from its own rows (Vent on another row, Bring Back), never sets one aside.
- Where two walls are near, the slanted face lies on the wall it leans out of (its level facing nearest that wall's), on the side the vent is on, not simply the nearest wall.
- The list scores such a vent as the floor register it was before only when its facing is its agreeing four-corner facing and it slants as this rule asks; a raw low reading is scored as before.
- The list still says "Floor" for it (Review in 3D draws it on its wall). "Lower wall" would change more than the word: the type suggestion and the guess at its air would turn from a supply register on the floor to a return low on a wall, which suits a kick-box supply less.

Task 87 (the owner's corner register of build 96, a vent model box laid flat on the floor): a vent model box without a rectangle inside it now first reads the depth of its frame at 7 by 7 points in the middle third of the box and fits a plane (`HVACDetectorBoxDepth`: at least 16 depth pixels, a point in each quarter, 1 cm root mean square at most, its top, bottom, left and right halves within 15 degrees of the whole, not edge on, a depth map of the camera picture's shape, and, after the review, 3 in 4 of a ring at 0.6 of the box within 2 cm of the plane, so a wall foot the depth map rounds into a bevel is not a slant; two vent model boxes on a plane join in the tracker up to 60 degrees apart, so depth fits and center hits on the floor or wall stay one vent); when that passes, the box is laid on that plane and its facing counts as a measured one with the four-corner sightings (`cornerNormal`, `cornerSightings`, `cornerAgreement`, and `depthPlaneSightings` for how many were depth fits), so this rule applies to it, and for a facing measured only by depth the test that the grille lies in the room is made on the middle third that was measured, since the box is loose around the vent; otherwise the box is placed on its center hit as before.

Unchanged: a candidate whose facing is not trusted, or one within 15 degrees of straight up, is a floor register lying flat, as before; one in the middle of the floor lies flat on it; a vent saved before this task, and any vent without a tilt, is drawn exactly as before. Nothing rewrites a saved vent.

## The vent bug hunt of build 96 (bughunt-vents.md, on the task 87 branch)

- A vent low in a wall whose facing was measured (four corners, or the depth of task 87) is kept on that wall's foot out to the 15 cm at which saving lays it on the wall (review 2), and up to task 65's 25 cm; a center hit keeps task 65's floor register rule (the controller's ruling: review C's real floor register read 9.4 cm up from its center hit, so a center hit can't tell the two apart).
- The tracker says which candidate a sighting joined, and its picture goes to that candidate; each frame pictures the vent model's boxes first, then the rectangle search's.
- A rejected, dismissed or saved spot keeps away only a sighting of the same thing: within 35 cm as before, facing within the list's 30 degrees, no side more than 3 times another (`HVACResolvedSpot`). When either facing was not measured as a plane (a vent model box on its center hit, a candidate or a dismissed spot whose facing is a mean of center hits, a rejection record) the facing may differ up to the tracker's 60 degrees, but only within its 20 cm (reviews 2 and 3). The list's join with saved vents and its "near a saved vent" use the same test. Two identical grilles side by side within 35 cm still count as one thing (task 65's slider register was seen again 28 cm from its own vent). A saved vent's joins are released by place only (35 cm): with two saved vents that near (a supply beside a return), deleting one keeps its joined candidates hidden while the other stays.
- Deleting a vent the scan found, in Review in 3D or on the camera screen, takes its confirmed answer and answered picture out, and the candidates joined with it are listed again the next time detection starts. A running search lets go of the vent's spot and of the spots within 5 cm that were the same thing (review 3).
- A vent model box laid on a plane takes its sides from where the rays through the middles of its edges meet that plane, so floor and ceiling vents seen at a slant keep their size front to back; a view more than 75 degrees from the plane's facing is refused.
- A flat vent is saved where Review in 3D draws it (on its surface); a tilted one keeps its measured place (b115), and one moved into the room keeps b85's few millimeters.
- A vent saved from a candidate records `detectedBy` (the search, the box source, the candidate) in its provenance; hvac-candidates.json lists each picture once; a refresh of the scan-finished list never puts back a row just answered, and a candidate already saved is not saved again; a chooser answer kept from a mark says `answeredDuringScan`.

## Scan pictures for the dataset

Settings, Research pictures, "Save scan pictures" (on by default, as the scan outlines and the detector are). While it is on, a scan saves one camera picture every 2 seconds, at most 150 per scan:

- into the room folder, `rooms/<room-id>/dataset-frames/frame-0001.jpg`, `frame-0001.json`, and so on; a later scan of the room goes on with the next number;
- the camera image at its own size (1920 by 1440 on the iPads of the project, in the camera's own landscape orientation, not turned), JPEG quality 0.85, nothing of the detection drawn on it;
- the sidecar (schema 2): `secondsSinceScanStart` (seconds from the start of the scan's pictures to this image; schema 1 had `frameTimestamp`, the camera image's time counted from the iPad's start, which task b98 took out so the lab can't tell when the iPad was switched on), `savedAt`, `scanStartedAt`, `cameraTransform` (camera to world in the frame of the scan, 16 numbers column major; null while the frame of the scan was not verified), `intrinsics` (9 numbers column major), `imageWidth`, `imageHeight`.

Space: about 0.6 MB per picture (synthetic pictures at that size and quality: 0.44 to 1.0 MB), so about 90 MB for 150 pictures, up to about 150 MB. A scan of 5 minutes reaches the 150.

The pictures stay on the iPad until their room (or project) is deleted, also after the lab has them: the owner's choice (2026-11-25, audit STORE-3). The room screen says "N scan pictures saved for the dataset." when the folder exists. The export does not include the pictures and its README does not name them: they are the owner's raw pictures of the rooms. The controller pulls them from the iPad with the room's files, as the device data pulls are done today. Deleting the room deletes them.

## How to measure on real frames

1. Check that "Save scan pictures for the dataset" is on (and, to compare in the app, "Trained vent detector"), and scan the rooms.
2. Pull the room folders from the iPad and copy each `dataset-frames/` out of the repository, and with it each `answered-pictures/` (task 62: the picture of every answered candidate, `<answerID>.jpg` with a sidecar of the answer, a labeled real crop).
   A tester without a cable sends them from Settings, Research pictures, "Share pictures for research" (task 71; moved there from Diagnostics in design batch E): one zip, `PhotographAir-pictures-<date>.zip`, with both folders, each room's annotations.json, room-geometry.json and hvac-candidates.json, and a manifest.json; unzip it and take the folders from `projects/<id>/rooms/<id>/`.
3. Box the vents by hand in Create ML's annotation format (see `Scripts/VentDetector/train.swift`), with the six labels; a frame with no vent keeps an empty list. Note the look-alikes too, as the spikes did.
4. Run the detector on the frames, as the app does:

   ```
   swiftc -O -o /tmp/detect-vents Scripts/VentDetector/detect.swift
   /tmp/detect-vents IndoorAirMapper/Resources/VentDetector.mlmodel <dataset-frames folder> <out.json> <annotations.json> 0.5
   ```

   It prints the vents found at IoU 0.5 (and with the right label) and the false boxes per picture. On the spike's held-out split r1 it gives 27 of the 36 vents of the six shapes, 24 with the right label, 0.26 false boxes per picture.
5. Compare with the rectangle search on the same frames, and with what the app offered in those rooms (`hvac-candidates.json`, `source` and `seenByDetector`).

## How to train again

The data is never in the repository. Keep the pictures and the annotation files outside it.

```
swiftc -O -o /tmp/train-vent-detector Scripts/VentDetector/train.swift
/tmp/train-vent-detector <images folder> <annotations.json> 500 <out.mlmodel>
```

- Split by room kind, never by picture, so the held-out side is rooms the model has not seen; measure on the held-out side with `detect.swift`.
- 500 iterations take about 14 minutes on an M1. The spike's run at 1000 was no better on held-out pictures and worse on the real junk.
- Run it through the lock script of the Mac (`with-sim-lock.sh`), at a load under 30, like any heavy job.
- Add the real frames of point 3 to the training side once they are boxed: that is what closes the gap between synthetic and real pictures.
- Replace `IndoorAirMapper/Resources/VentDetector.mlmodel` with the new file (same name, same six labels), say the new numbers here, and measure on the iPad before the switch goes on by default.

## What only the iPad can show

- The cost per frame on the A12Z (iPad Pro 11-inch, 2nd generation) and on the M1 iPad, and the load time (self test `hvac` with `-selfTestVentDetector`).
- Whether Vision's scaling of the 1920 by 1440 camera image gives the boxes the Mac gives; a frame of an iPad held upright reaches the model turned a quarter, as the rectangle search gets it.
- What it finds in the owner's rooms, and how often its boxes are joined with rectangles.
