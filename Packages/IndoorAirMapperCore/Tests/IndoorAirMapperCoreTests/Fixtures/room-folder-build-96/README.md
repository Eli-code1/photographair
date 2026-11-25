The Demo Classroom as build 96's own code wrote it (tag `build-96`), laid out as the disk store keeps it, with every
kind of file a room had then: the room, its scan, samplers and vents, airflow, the vent candidates and the marks of the
scan, the scan check, the saved map's record (the map itself is Apple's and stays out), a door change, a CO2 reading
and its chosen sensor (`co2-sensor.json`), a vent moved in from above the ceiling (`vent-moves.json`), a picture
(`photos/001.jpg` with its entry) and a scan picture (`dataset-frames/frame-0001.jpg` with its record), the picture check
(`people-check.json`: the picture marked to stay on the iPad, the scan picture let go after the send, which today waits for the checks to look again), the send record,
and the app wide vent answers (`hvac-answers.json`). Written once for audit TEST-8 with
`Tools/MakeOldRoomFolder.swift.txt` run inside the build-96 package, and never regenerated: `OldRoomFolderTests` opens it
with today's store. The pictures were added before the folder was kept (review of task 99). The manifest's `appVersion`
is set to 0.2.0, the app's version at build 96; the store itself writes the host's version, which on the Mac test host
is the macOS version. Made-up demo data only.
