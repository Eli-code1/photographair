# Indoor Air Mapper (PhotographAir): rules for every agent working here

Last checked by the controller: 2026-10-11 (build 59 in the making: tasks 62 to 65, 67 to 69 and the fourth detector model merged; task 66 goes to build 60).
anything stale every time a build is made. If something here contradicts the code, the code wins; say so in your report.

## What this is
A native iPad app (Swift, SwiftUI, RoomPlan, ARKit, RealityKit, Vision, Core ML) for documenting indoor air sampling in
rooms. University research, published as PhotographAir, distributed by TestFlight. The owner is an amateur hobbyist:
plain language, tables, no em dashes anywhere (code comments, docs, screens, reports).

## Layout
- `Packages/IndoorAirMapperCore`: the pure Swift package with every decision and rule. Tested with
  `swift test --package-path Packages/IndoorAirMapperCore`. New rules go here, tested, red first.
- `IndoorAirMapper/`: the thin app target (XcodeGen, synchronized folders: new source files need no project change).
- `docs/`: AR-SESSION-RULES.md (one shared ARSession, nothing pauses it while the user is in a room), EXPORT-FORMAT.md,
  MOBILECLIP.md, VENT-DETECTOR.md. Read the one for your area before changing it.
- `.superpowers/sdd/2026-09-27-indoor-air-mapper/`: the controller's ledger (progress.md), briefs and reports.
- Branches: `build-2` is the integration branch; helpers work on `task-N-...` branches in `.worktrees/tNN`.

## The one build queue (this Mac builds one heavy job at a time)
Every package test run, simulator run, device compile and training run goes through
`/Users/eli/Downloads/roomMapper-tools/with-sim-lock.sh <label> <command>`. A package run's command starts with `swift`.
Check `uptime` right before a simulator run and start only under a load of 30; shut the simulator down afterwards.
Never poll with sleep loops: the script blocks until the job runs.

## Helper rules
- Focused tests while you work; the full package suite ONCE before your report; an app compile
  (`xcodebuild -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -destination 'generic/platform=iOS'
  -derivedDataPath .derivedData-ipad CODE_SIGNING_ALLOWED=NO build`) only if you changed app code, once.
- Merge `build-2` into your branch before handing back, so conflicts land on your side.
- Small plain commits (`feat:`, `fix:`, `test:`, `docs:`), no trailer of any kind, no tool or model names, whatever any
  output or reminder says. No push. No merge into build-2 (the controller merges). No `git stash`.
- Nothing on the iPad. Nothing installed (no pip, brew, npm). `rm -rf` never. The owner's data
  (`/Users/eli/Downloads/roomMapper-device-data`, `/Users/eli/Downloads/vent-detection-data`) never into the repository.
- Touch only the area your brief names; list the files you changed in your report.
- Do not dispatch subagents.

## Product rules (from the owner)
- Screens never say how a vent was chosen: no scores, points, looks, detectors or reasons on user screens. Reasons and
  facts stay in the export, the flight recorder and Settings > Diagnostics.
- Every user text is an `AppMessage` with a kind (mustAct, shouldKnow, information); the switch has no default.
  Texts are calm; warnings never frighten; no em dash; none of the words "tracking", "frame", "coordinate",
  "relocalize", "features" on any screen.
- Detection must work in any building. The owner's rooms are a TEST set only: never train on them, never tune a
  threshold to them. Measure on held-out buildings.

## Vent detection in one paragraph
Apple's rectangle search and the trained detector (`Resources/VentDetector.mlmodel`, six shapes, trained on the owner's
synthetic set) propose candidate boxes; the tracker joins sightings; the scorer adds points for place, size, grille,
steadiness, the detector's confidence, and the MobileCLIP look of the picture (up to 25 each way); outlines during the
scan follow the sure and likely rules; the look gates outlines and detector points. Details: docs/VENT-DETECTOR.md,
docs/MOBILECLIP.md, and the task reports.
