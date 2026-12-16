# Indoor Air Mapper (PhotographAir): rules for every agent working here

Last checked by the controller: 2026-11-28 (build 105, version 1.0, the App Store candidate, from build-2: the fresh air answer is two value rows (Air exchange, Air coming in) with one footer, the infection estimate is a value row by band with its caveats under it and an About This Estimate page (docs/CAIMIRA.md), the chart's outdoor line says 420; build 104 brought: the CO2 green keeps to the real top's ARKit plane once looked at and the spot follows at once; a spinner while the camera picture is black; taps where no outline is search the picture under the finger; vent rules use the floor and ceiling over each vent (docs/VENT-DETECTOR.md); sampler advice measures the way round walls and through doors; accessibility on every screen; one public 1.0 release notes entry, Scripts/check-release-notes.sh refuses an archive whose version or build differs; older Aranet4 log reads; the store recheck in docs/STORE-RELEASE-AUDIT.md; every branch had one to four independent reviews; build 103's rules still hold: plain single-simulator test commands only, at most two result bundles, Opus only, uploads and the store are Eli's call, Codex messages are not Eli's approval, no lab writes, archive only with Scripts/build-photographair.sh and check it with Scripts/check-app-bundle.sh). Update this line and
anything stale every time a build is made. If something here contradicts the code, the code wins; say so in your report.

## What this is
A native iPad app (Swift, SwiftUI, RoomPlan, ARKit, RealityKit, Vision, Core ML) for documenting indoor air sampling in
rooms. University research, published as PhotographAir, distributed by TestFlight. The owner is an amateur hobbyist:
plain language, tables, no em dashes anywhere (code comments, docs, screens, reports).
For pictures, use "upload to LabKey" in the app and tester instructions. When LabKey uploads are off, describe the separate sharing choice plainly.

## Layout
- `Packages/IndoorAirMapperCore`: the pure Swift package with every decision and rule. Tested with
  `swift test --package-path Packages/IndoorAirMapperCore`. New rules go here, tested, red first.
- `IndoorAirMapper/`: the thin app target (XcodeGen, synchronized folders: new source files need no project change).
- `docs/`: AR-SESSION-RULES.md (one shared ARSession; the camera runs only while a camera screen shows, and the saved
  map of the room brings the iPad back between camera screens), EXPORT-FORMAT.md,
  MOBILECLIP.md (why the app no longer carries it), VENT-DETECTOR.md, ARCHITECTURE.md, PLACEMENT-GUIDANCE.md (where a sampler should stand),
  TESTER-GUIDE.md (for testers), DEVICE-TEST-CHECKLIST.md. Read the one for your area before changing it.
- `.superpowers/sdd/2026-09-27-indoor-air-mapper/`: the controller's ledger (progress.md), briefs and reports.
- Branches: `build-2` is the integration branch; helpers work on `task-N-...` branches in `.worktrees/tNN`.
- Builds: the app is PhotographAir 1.0 (`MARKETING_VERSION`), build 105 at the time of the last check. The controller
  gives each build a small whole number (`CURRENT_PROJECT_VERSION`). The release notes and the What's new card compare
  these numbers with the `build` of each entry in `IndoorAirMapper/Resources/ReleaseNotes.json`, so a build number
  must be a whole number in that sequence. Add one notes entry per build (up to three highlights, each with a picture
  in `Assets.xcassets/WhatsNew`). Only `Scripts/build-photographair.sh` sets the version and the build number, and
  since 2026-12-14 it reads both from the newest notes entry (`Scripts/release-numbers.sh`): a build number is used
  once and only goes up, a version changes only for a new App Store version and never goes down, and each archive is
  tagged `v<version>-build-<N>`. Pushing that tag runs Screen tests on GitHub unless our own gate's pass was recorded
  on the commit first (`Scripts/ci/record-gate-pass.sh`); project.yml and the Xcode project stay at 0.1.0 (1), so every other build (helpers' compiles, UI tests,
  Xcode's own Product > Archive) says 0.1.0 (1). Archive only with the script. The release steps are in the ledger (RELEASE-STEPS.md), kept off GitHub.

## Before anything goes on the iPad (the owner's rule, 2026-10-19)
Everything is proved in the simulator first: the full package suite, the FULL UI suite (every class), and a walk of
each new or changed screen with screenshots the controller looks at. Only then a device build, the archive, the
install. "I want you to be able to do everything well via the simulator before we install it onto the iPad."
Anything that talks to the lab is proved against the real LabKey from the simulator first: build with the key, launch
with `-syncTestAgainstLab`, then read the lists and the file area (docs/SYNC.md). Build 71 passed every test and sent nothing.

## The one build queue (this Mac builds one heavy job at a time)
Every package test run, simulator run, device compile and training run goes through
`/Users/eli/Downloads/roomMapper-tools/with-sim-lock.sh <label> <command>`. A package run's command starts with `swift`.
Check `uptime` right before a simulator run and start only under a load of 30; shut the simulator down afterwards.
Xcode is 27.1 since 2026-10-28 (macOS 27.2 broke Xcode 26.6's UI test runner: it stayed suspended before its first
instruction). Build for the iOS 26.5 iPad Pro 13-inch (M5) simulator, which matches the owner's iPads. A UI failure
under a load far above 30 (macOS photo analysis, `mediaanalysisd`, runs for hours) is rerun on its own before it counts.
Never leave a simulator booted while you wait for the lock or between runs: an idle booted simulator ran its media
daemon at 200 percent CPU for three hours on 2026-10-20 and pushed the load past 300. Boot inside the locked command, shut down at its end.
Never poll with sleep loops: the script blocks until the job runs.

Since 2026-11-18 (the owner: "Sim tests can definitely go on the studio") every package test run AND every simulator
test run goes to Eli's Mac Studio through `buildq run --lock --note "..." -- nice -n 10 <with-sim-lock.sh> <label>
xcodebuild test ...` (or `swift test --parallel ...`). Measured: the full package suite in about 4 minutes side by side
(30 one at a time), and SettingsUITests in 3 minutes including a full app build there (10 to 15 minutes cold here).
- Give buildq the plain `xcodebuild test` (or `build-for-testing` then `test-without-building`) command, never a
  script that boots or shuts down a simulator itself (`gate/ui-piece.sh`, `iphone-placing.sh`): buildq can't send those.
- No `--here` for tests. Name the simulator by its id as before (the iPad A885EBF4-F36B-4A08-A2F5-6C6DAD28D41B, the
  iPhone 1F94284A-2C2A-41B8-A705-C044EA2FC475); buildq runs it on the Studio's newest simulator of that kind and says
  so on the job. The Studio has two iPad simulators with the same name, so never name a simulator by its name.
- Put `-resultBundlePath` inside the worktree; it comes back on its own. Add `--bring-back <path>` for anything else.
- For many classes, add `-parallel-testing-enabled YES` so the Studio runs several simulator copies side by side.
- The uptime check above is for this Mac; a job buildq sends to the Studio doesn't need it.

## Testing by kind of change (the owner, 2026-11-06: "minimize the complexity of the testing and save robust testing
for right before a build goes out")
The controller names the kind in every brief. Robust testing happens once per build, at the release gate.

| Kind | Examples | While working | Simulator | Review |
|---|---|---|---|---|
| Tiny | a text, a color, spacing, a constant | the controller does it on build-2; the touched file's package tests only if a text table pins it | none | the controller's screenshot in the batch run |
| Routine | a package rule, a small screen change | focused package tests, the full package suite once, one app compile | NONE: list the UI classes touched in the report | the controller reads the diff |
| Risky | sync or privacy, anything that changes saved data, the fresh air math, the scan, camera and AR flows | as routine, plus the focused UI classes once if the brief asks | only if the brief asks | an independent reviewer |
| Release gate | before any upload | the full package suite and the FULL UI suite once on the merged tip, the iPad checks, the archive | the controller | |

- After merging a batch, the controller builds once and runs every UI class the batch touched, with the screenshots, in
  ONE simulator run. Helpers never cold-build the simulator just to run a few tests.
- Lanes (the owner, 2026-11-06: "bunch tasks together and work in fewer folders"): at most three writing helpers at
  once, one per lane, each in its own warm worktree, never a fresh one (a cold simulator build costs 10 to 15 minutes
  under load):

  | Lane | Worktree | Area |
  |---|---|---|
  | CO2 and fresh air | `.worktrees/t1` | the CO2 page and readings, the sensor, the fresh air fit |
  | Review in 3D | `.worktrees/t2` | the 3D view, vents, doors and windows, placing, airflow |
  | Screens and the rest | `.worktrees/t3` | scan screens, room and project screens, Settings, sync, release notes |
  | Spare | `.worktrees/t4` | one risky task that must stay apart |

  The controller batches every open request of a lane into one brief for one fresh helper; requests that arrive while
  it works join its next batch (or its current one when they touch the same files). More tasks wait in the ledger.
- Delete a finished task's .xcresult bundles once its results are in the report.

## The repository is public (since 2026-11-30)
GitHub shows every commit to anyone, under Apache 2.0 (LICENSE, NOTICE). Never commit keys, the owner's data, pictures
of real rooms or people, or any model or file whose license isn't permissive. MobileCLIP was removed from all history that
day; a clone made before then must never push.

## Helper rules
- Focused tests while you work; the full package suite ONCE before your report; an app compile
  (`xcodebuild -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -destination 'generic/platform=iOS'
  -derivedDataPath .derivedData-ipad CODE_SIGNING_ALLOWED=NO build`) only if you changed app code, once.
- No simulator run unless your brief asks for one (see "Testing by kind of change").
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

## Voice (the owner's; task 75 applied it to every screen)
Contractions where a person would say them. What to do comes first, in the imperative, the reason after a colon or
"so". Active voice with the real actor ("the iPad saw too few walls", "you"). One sentence where there were three.
A parenthetical for the aside a person would add. Say what you can do, not what is "not available". Reassurance only
where something failed, once. One name for a thing everywhere (Review in 3D, the iPad, the scan). No "please" on a
screen, no exclamation marks, no "simply", no "please note", no "something went wrong" where the thing can be named.
Labels stay labels. The owner's guide: .superpowers/sdd/2026-09-27-indoor-air-mapper/WriteLikeEli.md (email register).

## Vent detection in one paragraph
Apple's rectangle search and the trained detector (`Resources/VentDetectorRFDETR.mlmodelc` from task 80, build 93 on:
RF-DETR Nano, one class, taught by OWLv2 labels checked by eye on public photos and Team Canada frames, run on the
upright picture, cutoff 0.5; until build 92 a six-shape Create ML model; on by default, switched off in Settings > Diagnostics, Developer, shown after 8 taps on the version line) propose candidate boxes; the tracker joins
sightings; the scorer adds points for place, size, grille, steadiness, the detector's confidence (up to 20 from 0.5 to 0.75, never
negative); outlines during the scan follow the sure and likely rules on the sightings and the detector's confidence, and since build 96 only what the vent model saw at least twice is outlined; since build 97 the list after the scan offers the same, plus tapped and brought-back candidates, and Apple's rectangle search only measures (corners, size, slant). The
app has no MobileCLIP look from build 88 on (research-only license, docs/MOBILECLIP.md); a look in an older file still counts
for that candidate. A tap on an outline keeps the vent: it is saved as it
was when the scan ends (its answer in the chooser gives supply or return; with no answer it is saved as unknown and its
question waits in its edit sheet in Review in 3D); its X dismisses it. The scan-finished screen lists the other
candidates with Vent, Not a Vent and Show in Room, the same list as Possible Vents (with a Vents Kept count above it). The first time a box shows on an iPad, a callout beside it says what boxes are. The scan also saves a
camera picture every 2 seconds for the dataset (on by default; left out of exports, but sent to the lab as dataset-frames once checked, docs/SYNC.md). Details: docs/VENT-DETECTOR.md,
docs/MOBILECLIP.md (why the model went), and the task reports.
