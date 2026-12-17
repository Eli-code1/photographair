# Device test checklist

This is a checklist to run on the real iPad, in a real room. Nothing here can be done in the iOS Simulator or on a Mac: it all needs the LiDAR scanner, the camera, and someone actually walking around. Check off each box as you go, and write down anything that fails using the "How to send back results" section at the end.

## Before you start

- [ ] The iPad is charged (at least 50 percent recommended; a scan and annotation session can take a while).
- [ ] The iPad has enough free storage. Room scans, photos, and USDZ 3D models take real space; a few hundred MB free is a reasonable minimum for one room.
- [ ] Open **Settings > Diagnostics > System Status** in the app (Diagnostics is the last row of Settings) and confirm every row is green (LiDAR, camera, scene reconstruction, storage available, current project writable). If anything is not green, fix it before continuing; the row itself tells you what is wrong and, where possible, gives you an "Open Settings" button.
- [ ] The developer profile is trusted: **Settings > General > VPN & Device Management** on the iPad shows your Apple ID or team as trusted. If the app will not open at all, this is the most likely reason (see the README's Troubleshooting section).

## Device smoke test (spec §102)

A quick pass to catch anything badly broken before testing anything more detailed.

1. Build the project and install it on the iPad. **What you should see:** the build succeeds and the app installs without an error.
2. Launch the app. **What you should see:** the Projects screen appears within a few seconds.
3. Create a project. **What you should see:** the project appears in the list.
4. Start a room scan. **What you should see:** the scan guidance screen, then the camera opens.
5. Let RoomPlan run for a few seconds. **What you should see:** the on-screen room outline starts appearing as you move the iPad.
6. Finish the scan. **What you should see:** the app does not crash, and you are taken to a result screen.

If this fails: note exactly which step failed and screenshot the screen (see "How to send back results").

## Real-device verification checkpoints (spec §110)

- [ ] **RoomPlan opens.** Starting a scan actually opens the camera and begins detecting the room.
- [ ] **Room scan completes.** Walking around a room and tapping Finish Room produces a finished room model, not a stuck or crashed screen.
- [ ] **AR raycast places a sampler.** Tapping to place a sampler while pointed at a real surface results in a marker appearing at that surface, not an error and not a marker at the wrong place.
- [ ] **The sampler marker stays aligned while you move around the room.** Walk a full loop around the room after placing a marker; it should stay visually attached to the same real-world spot the whole time.
- [ ] **HVAC detection gets camera frames.** With automatic HVAC detection turned on (Settings), point the iPad at a real HVAC vent for several seconds; a candidate should eventually be suggested (see the "Does HVAC work?" section below for what to expect from candidates in general).
- [ ] **Export opens outside the app.** After exporting a project, save the ZIP to Files, and confirm you can open it there (or on a Mac) without the app running.

## "Does it run?" checklist (spec §129)

- [ ] Project compiles
- [ ] No fatal build errors
- [ ] App installs
- [ ] App launches
- [ ] Home screen (Projects) loads
- [ ] Existing projects load after relaunching the app
- [ ] New project creation works
- [ ] No crash on basic navigation (opening a project, a room, Settings, and back)

## "Does scanning work?" checklist (spec §130)

- [ ] Camera permission is requested the first time
- [ ] RoomPlan starts
- [ ] LiDAR geometry appears on screen as you move the iPad
- [ ] You can tap Finish Room at any time to end the scan (no minimum since task 109)
- [ ] The scan's completion callback fires (you are taken to a result screen, not left hanging)
- [ ] A finished room model (`CapturedRoom`) is generated
- [ ] The room is stored (visible in the room list afterward)
- [ ] The room review screen opens and shows the model
- [ ] During a scan, touch the bottom edge for a moment (or pull Notification Center a centimeter and let go): outlines keep coming, and the scan-finished screen doesn't ask for Check Position. Settings > Diagnostics' recording says either "the frames kept coming after the app became active" or, when the camera really stopped, "the frames stopped after the app became active" (task 100, audit SCAN-3)
- [ ] The other side (review of task 100, item 8): during a scan, swipe up to the app switcher and straight back, as fast as you can, so the camera really stops for a moment. The scan-finished screen asks for Check Position, and the recording says "the camera stopped while it was inactive", "the frames stopped after the app became active" or "counted as an interruption". A line "the watch's looks were ... s apart (the app was held up)" means the app, not the camera, decided it (review 2 of task 100), so note it too. If it says "the frames kept coming" after such a stop, tell the controller: then a camera can restart faster than the app's 0.25 s check assumes (it rests on the 0.42 s a session run took, not a measured system stop)

## "Does sampler placement work?" checklist (spec §131)

- [ ] The camera screen (**Place Samplers and Vents** on the room, titled "Place with the Camera") opens
- [ ] Tapping on a real surface successfully raycasts (finds a 3D point)
- [ ] A marker appears at that point
- [ ] The marker stays spatially stable as you walk around
- [ ] The sampler form (ID, type, and so on) saves without an error
- [ ] The metadata you entered is still there if you back out and return
- [ ] The marker appears correctly placed in the 3D room review afterward

## "Does HVAC work?" checklist (spec §132)

- [ ] A manual supply vent can be added
- [ ] A manual return vent can be added
- [ ] The automatic detector works while you point at a real vent during a scan: a thin outline appears over it after a few sightings (there is no "looking" indicator)
- [ ] Candidates appear after viewing a real vent from a few different angles
- [ ] A false-positive candidate (a light fixture, ceiling tile, picture frame, or window mistaken for a vent) can be rejected
- [ ] A real candidate can be confirmed
- [ ] You can answer the type question when confirming ("Does air come out of it, or go in?": Air comes out, Air goes in, Not sure, with the suggested one already chosen), and "More" offers supply, return, exhaust, and not sure
- [ ] During a scan, a likely vent gets a thin outline over the camera picture; a tap inside keeps it and shows a small chooser near it (Air comes out, Air goes in, Not sure, and an X) while the scan keeps running; a tile stores the answer (the vent is then saved with that answer as the scan ends, with no row of its own on the scan-finished screen; with no answer it is saved as Not sure and its question waits in its edit sheet in Review in 3D), and the X on the outline dismisses it
- [ ] A room that is not scanned yet shows one big Scan Room button, and no Review in 3D and no Possible Vents
- [ ] After closing the app and coming back to a scanned room, Place Samplers and Vents asks you to look around, finds the room, and a point placed there lies where the same point placed after the scan lies (the self test `comeBack` measures this)
- [ ] Two candidates that are really the same vent seen from different angles get merged into one, not saved twice
- [ ] A saved HVAC feature survives an app restart

### Acceptance Test F: automatic HVAC (spec §165)

In a room with a visible diffuser (a ceiling vent cover): view it from multiple angles, wait for a candidate to become stable, confirm it, label it Supply, and check that the dimensions the app estimated are plausible for that vent (not wildly too big or small). Save, and confirm the saved HVAC feature appears in the 3D review. **If detection fails or never stabilizes, manual placement must still succeed** using the same real vent; that is the actual requirement, not a perfect detector.

### Acceptance Test G: false positives (spec §166)

Deliberately point the iPad at a ceiling tile, a light fixture, a monitor, a picture frame, and a window, one at a time. **What you should see:** the app does not instantly declare any of them an HVAC feature with high confidence, you can reject a candidate that does appear, and a rejected object does not immediately come back as a new candidate a few seconds later.

## "Does export work?" checklist (spec §133)

- [ ] The Export button works (does not hang or crash)
- [ ] A ZIP archive is generated
- [ ] `room.usdz` exists inside it (for a room that was scanned with RoomPlan)
- [ ] The JSON files exist
- [ ] The JSON files parse (open one in a text editor or a JSON viewer and confirm it is not truncated or garbled)
- [ ] `samplers.csv` exists
- [ ] `hvac.csv` exists
- [ ] Row counts in the CSV files match the number of samplers and HVAC features you actually placed
- [ ] The Share Sheet opens and you can save the file to the Files app (or AirDrop it, email it, and so on)

### Acceptance Test H: export (spec §167)

With a project that has a room, a sampler, and an HVAC feature: export it, save the ZIP to Files, open the ZIP there, and inspect its contents. Parse a JSON file, check a CSV file, and open the USDZ file (Files can preview USDZ directly with a tap). All of it should be readable and consistent with what you actually placed.

## Acceptance tests A to E and I (spec §160 to §164, §168)

- [ ] **Test A, launch:** clean build, install on the LiDAR iPad, launch, Projects screen appears, no crash.
- [ ] **Test B, room scan:** create a project named "Test", start a room scan, walk around an ordinary room, finish, confirm the room processes and a 3D model appears (it is saved by itself, there is no save step).
- [ ] **Test C, persistence:** scan a room, save, force-quit the app (swipe it away in the App Switcher, do not just background it), relaunch, open the project, open the room. The room and its model should still be there.
- [ ] **Test D, sampler:** with a physical sampler sitting on a table, enter sampler placement mode, place it as TEST-001, walk around the room, confirm the marker stays correctly positioned the whole time, save, then force-quit and reopen the project. TEST-001 should still be correctly aligned in the model.
- [ ] **Test E, manual HVAC:** add a manual supply vent and a manual return vent, save, review the model, restart the app, and confirm both features are still there.
- [ ] **Test I, airflow:** set up a room with a supply vent, a sampler, and a return vent roughly in a line. In the Airflow tab turn on Show airflow (no alert comes first). Confirm arrows or streamlines appear, that they visibly respect walls (do not pass straight through one), that the sampler marker is still visible, and that nothing on screen shows a speed in m/s, a flow rate in CFM, or any other invented number: everything should be clearly labeled as an estimate.

## Full end-to-end field test (spec §169)

Do this once, in a real room, on the actual deployment iPad, starting from a fresh install, before relying on the app for a real deployment:

1. Create a project.
2. Scan a real room.
3. Finish the scan.
4. Confirm or add HVAC features.
5. Place a sampler.
6. Add the sampler's ID.
7. Take a reference photo.
8. Review the room in 3D.
9. Save (this should already have been happening automatically at every step; this is just confirming nothing is pending).
10. Force-quit the app.
11. Reopen it.
12. Confirm every piece of data from steps 2 through 8 is still there and correct.
13. Export the project.
14. Open the export outside the app (Files, or a Mac).

## Things only a person can check

These are the parts of the app that the automated device self-test (a debug tool that exercises the store and scan flow with the iPad sitting still) genuinely could not verify, because nobody was holding the iPad while it ran:

- **Walking while scanning.** The self-test could confirm that RoomPlan produces and saves a room while the iPad is stationary, but not what happens during an actual walk around a room, including whether the scan guidance is followed naturally or is confusing in practice.
- **A marker staying in place while a person walks around an object.** This needs a person to physically circle a table, a sampler, or a vent and watch whether the marker drifts.
- **Locking and unlocking the iPad, or switching apps, during annotation**, and then coming back to confirm the AR session recovered correctly (or told you plainly that it could not).
- **A real HVAC vent in view.** All detection logic is unit tested against synthetic rectangles in the package, and a stationary self-test cannot aim a camera at a real diffuser, grille, or return.
- **The Share Sheet actually reaching the Files app** (or AirDrop, Mail, and so on) from a real export, including confirming the file that lands there opens correctly.

## How to send back results

If anything above fails, or behaves unexpectedly, please include:

- **The exported ZIP file**, if you got far enough to export (even a failed or incomplete one, if the app allowed you to save it).
- **A screenshot of Settings > Diagnostics** from right after the problem happened. It shows the last vent answer, the HVAC candidate count, the last save and export status, and other live details that are otherwise gone the moment you leave the screen.
- **A screenshot of Settings > Diagnostics > System Status.**
- **The exact text of any error message or alert** the app showed (a screenshot is fine, or copy it out if you can).
- Roughly what you were doing right before it happened (which step in this checklist, what room, how big it was, and anything unusual about the room, like lots of glass or very low light).

## Design D: the vent form, airflow, the camera toolbar, the 3D lists
- [ ] Camera screen: the toolbar reads Sampler, Vent, Photo, Possible Vents (with the count when there are some), More; More holds Measure only; no Reference Point; no "Everything is saved automatically." line (the green Saved line after a save stays).
- [ ] Place a vent with the camera: the form shows the three tiles, Size as a value with Change, Direction as one row (for air that comes out), and Notes, all without scrolling in portrait. After Looks right the size is the outline's; Change opens the sliders on it, and a moved slider saves the new size.
- [ ] Measure by corners is under Change and still sets the size.
- [ ] 3D review: Add > Vent offers Air comes out, Air goes in, Not sure; the form has the tiles and More (Exhaust under More).
- [ ] 3D review: the title is the room's name and Back leads to the room. The Room tab is one list (size, floor area, volume, then doors and windows; no list of objects). Sampler rows read like "AerosolSense, on the table, 1.12 m"; vent rows like "On the ceiling, 30 × 30 cm"; Supply to return is in the Vents tab.
- [ ] Airflow tab: one switch "Show airflow", Less / Normal / More; the Show menu has no airflow switch; Settings has no streamlines switch.
- [ ] A room with reference points from an older build still draws them, and they are in the export.

## Review Pictures (pictures upload to LabKey only after a person's look)
- [ ] After a scan with Save scan pictures on, the room shows "Review pictures before uploading to LabKey" (or "before sharing" with uploads off) while pictures wait.
- [ ] Review Pictures opens with its marks on; a picture with a person, a badge, papers or a screen in it is marked "Stays on this iPad". The iPad checks every waiting picture; any it didn't finish is marked for upload like the other pictures it didn't flag (the owner's decision of 2026-11-25), with the line saying so.
- [ ] A tap changes a mark, the larger preview has Keep on This iPad and Allow Upload to LabKey, and Done saves the marks. A picture marked to stay never shows up at the lab or in an export.
- [ ] Leave the room and come back: the marks are as you left them, and the card goes once nothing waits.

## The CO2 sensor (Aranet4)
- [ ] With the sensor near the iPad, the room's CO2 page finds it; Start asks where the sensor sits, then the reading runs and the chart fills minute by minute.
- [ ] Leave the app for a while and come back: the reading still runs, and the minutes from while you were away come in by themselves.
- [ ] Stop reads the sensor's log with a line and a percent, and the past reading shows its minutes and chart. The "Outdoor air" caption doesn't sit on the curve.
- [ ] With an Aranet4 on older firmware (one whose log comes the V1 way; the flight recorder's "history ... way=v1" line says so), Stop reads the whole log in one try (task 140). The flight recorder shows "history v1 ... asking=1" for each of the four parameters and "ended: complete", with no "notifications never confirmed on", "refused" or "out of time". An "asking=2" line means the first pass came back short and the iPad asked for the rest on the same connection (the safeguard most likely to matter; waiting for notifications to be on first is ordinary Bluetooth practice, though the community client writes the command first). Run it twice in a row: the second read starts cleanly too. If no such sensor is at hand, say so in the report; the newer sensors don't use this path.
- [ ] Time a long reading's save on the iPad (audit CO2UI-6): with a reading that has run for about 3.5 days on the CO2 page, the app writes the whole readings file again once a minute (task 92 kept that, so a cut-short write never loses rows). Scroll the chart and tap around the page across a minute change, and time any pause with a stopwatch. Write the time down; a pause you can feel is worth reporting.

## Sending to the lab
- [ ] Settings, Sync shows the status line ("Everything sent", "Sending, N files left", "Waiting for Wi-Fi" and so on) and the last sent time.
- [ ] With Send to the lab on and Wi-Fi, a new room's files go within a few minutes; pictures go only after Review Pictures, and only those allowed.
- [ ] Pause sync stops new uploads from starting; Send to the lab off stops everything.
- [ ] Check at LabKey (or ask the lab) that the room, its CO2 readings and the allowed pictures arrived, and nothing marked to stay did.

