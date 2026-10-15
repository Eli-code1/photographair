# PhotographAir to LabKey: the relay design

Written 2026-10-13 for the owner to correct before anything is built. Plain language; where it says "decide", the owner decides.

## What this is for

Everything the app collects on an iPad should end up, without hand work, in the lab's LabKey folder
`dho/projects/evirus/photographair` on `dholk.primate.wisc.edu`: the pictures taken during scans, the answered vent
pictures, the room photos, the project export (rooms, samplers, vents, airflow, 3D models), and the facts about them as
rows that can be searched and graphed. "Easily" means: the person taps nothing special. The iPad sends on its own
whenever it can reach the relay, and the person can see in Settings that it did.

## What is in the folder today

| Thing | State |
|---|---|
| Folder | exists, empty of app data (two unrelated lists: active_grants, all_purchases) |
| Modules available on the server | Lists, File Content (file repository with WebDAV), Pipeline, Experiment, ETL, Search, Wiki |
| The owner's rights | read, insert, update rows; upload files. Not folder admin: cannot create lists or deploy a module |
| Server | LabKey Professional with Premium features; CAS and LDAP sign-in; API keys available to users |

So one ask goes to the lab's LabKey admin before the server side can be made (section "Asks").

## Three ways to do it, and the pick

| Way | How | Good | Bad |
|---|---|---|---|
| A. iPad straight to LabKey | The app uploads with a LabKey API key over WebDAV and the rows API | nothing new to run | the iPad holds a key to the lab server; every iPad needs its own; nothing checks or sorts the files on arrival; uploads of hundreds of pictures from a field iPad with no retry logic beyond the app's own |
| B. A relay in between (the pick) | The app sends to a small service the lab runs. The relay checks every file, stores it, and pushes it into LabKey with one service key. The iPad never sees the LabKey key | one place to retry, check, rename, and dedupe; iPads pair with a code and can be revoked; old data on the Mac can be imported through the same door; LabKey can be swapped or added to later without an app change | one small service to run and keep running |
| C. LabKey pipeline only | Files dropped into the folder by WebDAV; a LabKey pipeline job sorts them into lists | all inside LabKey | still needs the iPad to hold a key (A's problem), and the pipeline job needs a server-side module the admin deploys and the owner cannot change himself |

Pick B. The relay is small on purpose: one process, one SQLite file of its own state, a folder of files it has accepted, and a push loop into LabKey.

## The shape

```
iPad (PhotographAir)                 relay (lab machine)                      LabKey folder photographair
-------------------                  -------------------                      ----------------------------
Settings > Sync                      HTTPS, device tokens                     @files/ (the file repository)
  enrolls itself, first run ----->    accepts files by content hash   ----->     devices/<device>/projects/<project>/rooms/<room>/...
  queues every new file              verifies size and hash                    exports/<project>-<date>.zip
  sends when it can reach            keeps a copy until LabKey holds it      lists (rows): Devices, Projects, Rooms, Samplers,
  shows "Sent, N waiting"            pushes files by WebDAV, rows by API        Vents, Pictures, Uploads
  deletes pictures LabKey holds      answers "LabKey holds it" per file       a dashboard web part: recent uploads, rooms per site
```

## What gets sent

Everything the app keeps for a project, in this order of importance:

| Kind | From the iPad | Size, typical | Goes to |
|---|---|---|---|
| Project export ZIP | made the same way as Export Project, once per change of a project | 5 to 150 MB | `exports/`, and its JSON is read into the lists |
| Scan pictures | `dataset-frames/*.jpg` with the `.json` pose sidecar | 100 to 150 pictures per scan, about 60 to 100 MB | `.../rooms/<room>/dataset-frames/` and a row each in Pictures |
| Answered vent pictures | `answered-pictures/<answer>.jpg` | a few per room, 0.5 MB each | `.../rooms/<room>/answered-pictures/` and a row each in Pictures, with the answer |
| Room photos | `photos/` | few | `.../rooms/<room>/photos/` |
| The scan marks and candidate files | `hvac-scan-marks.json`, `hvac-candidates.json` | small | next to the room files |
| World map | `world-map.arworldmap` | 5 to 30 MB | with the export ZIP only (it is in there already) |

The share-for-research zip of Settings stays as it is: that one is for a tester without a relay.

## Capture everything (owner's rule, 2026-10-13: "data maximalists")

The relay only moves what the iPad keeps, so the iPad must keep more. Today a scan keeps one camera picture every 2 seconds, at most 150, with the pose and intrinsics. With the relay in place the app keeps, per scan:

| What | Today | With the relay | Size per 5-minute scan |
|---|---|---|---|
| Camera pictures with pose and intrinsics | every 2 s, at most 150 | every 0.5 s, no cap (decide: every frame at 1 s would be the same count at twice the size) | about 600 pictures, 300 to 500 MB |
| Depth map and its confidence map per saved picture | not kept | kept as 16-bit PNGs next to the picture (the LiDAR depth ARKit already produces for the vent search) | about 150 MB |
| The room mesh ARKit builds during the scan | not kept | kept once at the end as an OBJ, with the RoomPlan model that is kept already | 5 to 20 MB |
| ARKit's world map | kept | kept, sent on its own, not only inside the export | 5 to 30 MB |
| Every vent sighting the tracker made, with its box, scores and picture crop | the flight recorder keeps the facts, crops only for candidates | all kept as today's `hvac-candidates.json` plus a crop per sighting | 10 to 40 MB |
| The scan marks the person tapped and every answer given | kept | kept, and the time of each tap | small |
| The flight recorder of the scan and the self-test logs | kept | kept | small |
| The device: model, iPadOS, app build, free space, battery at the start and end of the scan | not kept | kept in the scan's `scan.json` | small |
| The iPad's motion during the scan (pose at 10 Hz, independent of the pictures) | not kept | kept as one CSV | small |

Why every 0.5 s and not the 2 s of today, from the owner's own 191 saved pictures of 2026-10-13: between two saved pictures the iPad moves a median 0.33 m and the view turns a median 24 degrees, and a quarter of the pairs turn more than 51 degrees, so whole views go by unsaved. The tracker had 30 stable vent sightings in those rooms, in view for a median 9 s, and 10 of the 30 have no saved picture at all, 2 have one. At 0.5 s the steps shrink to about 6 degrees and 8 cm, every sighting of 4 s or more gets eight views from different angles and distances, which is the variety a detector learns from; at 30 frames a second the pictures would be near duplicates (under 1 degree apart) for 60 times the bytes. So 0.5 s is the rate at which consecutive pictures still differ and no sighting is missed. The pruning rule below keeps the still views from piling up.

Per room that is 0.5 to 0.8 GB. A project of ten rooms is 5 to 8 GB, which an iPad holds easily and the relay moves overnight on Wi-Fi. LabKey's file storage is the lab's; the LabKey admin should hear the number. The rule that pictures are never exported into the project ZIP stays; the relay carries them on its own.

What changes on the iPad for this: the capture rate and cap (constants in `DatasetFrames`), a depth writer next to the picture writer, the mesh and motion writers in the scan flow, and `scan.json`. The screens change nothing; "Save scan pictures" in Settings stays the one switch and is on.

### Pruning: keep every useful picture, drop the junk (owner, 2026-10-13)

Measured on 146 of the owner's scan pictures from 2026-10-11 (one every 2 s while walking): none dark, none blurred, none a near duplicate of the one before, 8 percent looking more than 60 degrees down and 2 percent of those also still. At one every 0.5 s the still and duplicate share grows, and that is where the waste is. The rule, applied at capture time in the package (`DatasetFrames.shouldKeep`), tested on the owner's frames as a test set:

| Drop when | Why |
|---|---|
| the picture is dark (mean grey under 40) or the depth map says everything is nearer than 0.3 m | lens covered, iPad face down on a table |
| the camera looks more than 60 degrees down and has not moved 3 cm or turned 2 degrees since the last kept picture | resting on a table or a lap |
| it has not moved 5 cm or turned 3 degrees since the last kept picture, and the last kept one is less than 5 s old | the same view again; one picture every 5 s of a still view keeps the record without the pile |
| the picture is blurred (Laplacian variance under 30 at 480 by 360) while the camera turned faster than 60 degrees per second | motion blur, nothing a model learns from |

Never dropped: a picture in which the tracker saw a vent or the person tapped an outline, whatever the rules say. Every dropped picture leaves one line in the scan's `scan.json` (its time, the rule), so the count of what was not kept is known. The thresholds above are starting values; the test set of the owner's rooms says how many they drop, and the real test is a scan of a new room with the rate at 0.5 s.

A decision for the owner: send project notes and investigator names too? The export ZIP has them. The lab server is inside the university and the folder is the lab's, so the proposal is yes, everything. The research share zip keeps leaving them out.

## The iPad side

New in Settings, a section "Sync":

| Row | What it does |
|---|---|
| Sync | on by default; a switch to pause it (for a day without Wi-Fi, say) |
| Status | "Everything sent", "Sending, 42 files left", "Waiting for the relay" (not reachable), "Paused" |
| Sync now | sends at once instead of waiting for the next chance |
| Free space | "Delete 312 pictures LabKey already holds" with the size; the app deletes nothing on its own (decide: automatic after 30 days?) |
| Last sent | date, files, size |

No pairing, no code (owner, 2026-10-13: "syncing should be automatic by default"). The TestFlight build carries the relay's address and an enrollment secret. On first launch the app enrolls itself: it sends the secret and its own device id, and the relay answers with a device token the app keeps in the keychain. From then on it sends on its own. The device appears as a row of the Devices list in LabKey, where `Allowed` can be set to no; a revoked iPad stops at once and Settings says so. The cost of no code: anyone with the TestFlight build can upload, which is what a research tool wants; the relay still checks every file and every device is named.

The queue: a package rule lists what a room owns that is not yet sent, by content hash (SHA-256), in the order above. The app sends with a background URLSession, so sending continues with the app closed and across cable moves. Nothing changes in the scan or the room screens; the detection pictures are written as they are today.

Rules for the queue (tested in the package):

- A file is "sent" when the relay says LabKey holds it, not when the upload finished.
- A file whose hash the relay already knows is not uploaded again (so a reinstalled app or a second iPad with the same export does not double the files).
- The export ZIP is rebuilt and sent only when something in the project changed since the last sent one (a project version number the store keeps).
- Pictures are deleted from the iPad only when the person asks in Settings and only the ones marked "LabKey holds it".
- On no relay, the app behaves exactly as today. The feature is off until paired.

Screens follow the product rules: calm texts, nothing about how vents are chosen, no banned words.

### Poor Wi-Fi and no Wi-Fi (owner, 2026-10-13: "it is ok if we don't have immediate upload")

The iPad is the store of record until the relay says LabKey holds a file, so nothing depends on the network at scan time. The queue is built for a bad connection:

| Rule | Why |
|---|---|
| Uploads run in a background session the system schedules (`URLSession` background configuration, discretionary) | iOS sends when the iPad is on Wi-Fi and power, keeps going with the app closed, and backs off on its own when the link drops |
| Wi-Fi only by default; a switch in Settings allows cellular | a 0.6 GB room over a hotspot is a surprise bill; the person decides |
| Low Data Mode and constrained networks are respected | the system's own signal that the link is poor |
| Small and important first: room files, taps and answers, the export, answered pictures; scan pictures and depth last | the facts of a room reach the lab in a minute on any link; the bulk follows when it can |
| Files over 8 MB go in 8 MB parts with `Content-Range`; the relay keeps partial files and answers the bytes held | a dropped link costs at most one part, never the file |
| Every file is named by its hash; a restart asks the relay what it holds and skips that | an app relaunch or a reinstall never sends twice |
| Retry with growing waits (1 min, 5, 15, 60) and no limit; the relay refuses nothing for being late | a week offline is fine |
| Pause under 20 percent battery; resume on power | a scan day is not cut short by syncing |
| Settings shows "N files waiting, M MB, last sent <time>"; nothing nags | the person can see it is working and otherwise forget it |
| Pictures are deleted from the iPad only when the person asks, and only ones LabKey holds | a bad week of Wi-Fi fills the iPad but loses nothing |

What a scan day in a building with no usable Wi-Fi looks like: the person scans ten rooms (6 GB), drives home, puts the iPad on its charger on the home Wi-Fi, and it is in LabKey by the morning. The relay on the VM holds about ten rooms while LabKey is unreachable (a 10 GB disk, owner's choice); beyond that the iPads wait, and nothing is lost.

## The relay

A small service in Python (FastAPI, the `labkey` Python client for rows, plain HTTPS for WebDAV), its own SQLite file, run as one Docker container on a Google Cloud VM (section "Decisions"). The VM is only a door: it holds a file until LabKey confirms it, then drops its copy, so a lost VM loses nothing that LabKey already has, and the relay's own SQLite file is copied to the LabKey folder nightly as a record. Why Python and not Swift: the LabKey client library exists for Python and the lab already runs Python; the relay has no user screens.

Endpoints, all under `/v1`, all with the device token in a header:

| Call | Does |
|---|---|
| `POST /enroll` with the build's secret and the device id | gives the device its token (the only call without a token) |
| `POST /batches` with a manifest (files: path, bytes, SHA-256, kind, project, room) | answers which hashes are new; opens a batch |
| `PUT /batches/{id}/files/{sha256}` with the bytes, `Content-Range` for a resume | stores the file; answers the bytes held so far |
| `POST /batches/{id}/complete` | the relay checks every hash, then pushes to LabKey |
| `GET /batches/{id}` | per file: received, checked, in LabKey; errors in plain words |
| `GET /status` | what the Settings status row shows |

Files up to 32 MB go in one PUT; larger ones in 8 MB parts with a resume. The relay keeps a file until LabKey confirms it (WebDAV PUT then a HEAD with the same size), then marks it held. It retries LabKey every few minutes for as long as needed; the iPad never has to resend.

The push into LabKey:

1. The file goes to `@files/devices/<device>/projects/<projectID>/rooms/<roomID>/<kind>/<name>` by WebDAV.
2. One row goes into the Pictures list (or the export's rows into Projects, Rooms, Samplers, Vents) with the file path, by the rows API, in one insert per batch.
3. One row per batch goes into Uploads (device, started, finished, files, bytes, outcome).

Also a command line for the Mac: `relay import <folder>` sends an existing device pull (the `roomMapper-device-data` folders) through the same door, so every scan already on the Mac lands in LabKey too.

No admin page on the relay (owner, 2026-10-13: "make sure all management of that works through LabKey"). The Devices list in LabKey is the one place devices are managed: the relay writes a row when an iPad enrolls (device id, name, model, app build, enrolled on), and reads the list's `Allowed` column (a yes/no the person edits in LabKey) before it accepts a batch, refreshed every minute. Setting `Allowed` to no revokes the iPad; the app's next attempt is refused and Settings says "Sync is paused by the lab". The Uploads list is the batch log, with an `Outcome` column (received, in LabKey, failed with the reason) and a `Retry` yes/no the person can flip to make the relay push a batch again; the relay retries failed pushes on its own anyway, every few minutes. The dashboard web part shows devices and the last uploads from those two lists, so the lab's usual LabKey pages are the whole console. The relay's own web pages are two: `/health` for a monitor and nothing else; the enrollment secret and the LabKey key live only in the VM's configuration.

## The LabKey side

Lists in the folder, made once (by the admin, or by the owner once he is folder admin), then filled by the relay:

| List | Key | Columns |
|---|---|---|
| Devices | device id | name, iPad model, app build last seen, enrolled on, last upload, Allowed (yes/no, edited in LabKey) |
| Projects | projectID | name, site, investigator, date, notes, device, last export, export file |
| Rooms | roomID | projectID, name, scan status, scanned on, alignment verdict, sampler count, vent count, picture count, folder |
| Samplers | sampler row id | roomID, sampler ID, type, x, y, z, distance to floor, distance to nearest vent, notes |
| Vents | vent row id | roomID, type, x, y, z, width, height, source (found or by hand), marked during scan, reference picture |
| Pictures | picture row id | roomID, kind (scan, answered, photo), file path, taken at, pose (16 numbers), answer (vent type or not a vent), bytes, SHA-256 |
| Uploads | batch id | device, started, finished, files, bytes, Outcome, Retry (yes/no, edited in LabKey) |

### Click a room, see it in 3D (owner, 2026-10-13)

Every row of the Rooms list carries a "View in 3D" link (a URL column of the list, built from the room id). It opens a page of the `photographair` module that draws the room in the browser: the walls, doors, windows and furniture from the room's `room-geometry.json`, the samplers and vents from `annotations.json`, read straight from the file repository, drawn with a small 3D library shipped inside the module (the same picture the app's "Export 3D Models With Samplers and Vents" gives, with orbit, zoom and a click on a sampler or vent to see its facts). Next to it, a link to the room's `room.usdz`, which an iPad or a Mac opens in Quick Look for the scanned model itself. The file browser gets the same link on each room folder through the module's file view. Nothing is converted on the relay; the browser draws from the files as they are.

Queries and a dashboard web part, delivered as a small file-based module `photographair` (queries and views only, no Java) so they live in files the owner can change: rooms per site with counts, vents per type, pictures per room, uploads of the last week. The module needs the admin to drop it into the server's module folder once; until then the same queries can be saved by hand in the folder.

Why lists and the file repository, not assays or sample types: the data is rooms and files, not runs of an instrument; lists are the simplest thing in LabKey that can be searched, filtered, joined and exported, and files in `@files` show in LabKey's own file browser with previews.

## Asks (before the server side can be built)

1. The LabKey admin: make the owner a folder admin of `dho/projects/evirus/photographair` (to create the lists and enable the file repository), or create the seven lists from the definitions the plan will supply.
2. The LabKey admin: a service account, or the owner's own API key, for the relay. The key lives on the relay only.
3. A machine for the relay (next section).

## Decisions for the owner

| Decision | Proposal | Why |
|---|---|---|
| Where the relay runs | a small Google Cloud VM (owner's decision, 2026-10-13): one e2-micro, a 10 GB disk, Docker, a hostname with HTTPS from Let's Encrypt | reachable from anywhere, so any paired iPad syncs from the field; nothing to keep awake at home. About 14 dollars a month; the relay keeps only what LabKey has not confirmed yet, so about 6 GB of buffer (ten rooms) is enough, and past 90 percent the iPads simply wait |
| Reachable from outside the house? | yes, from the start | a GCP VM has a public address; the relay accepts only enrolled devices that LabKey's Devices list allows |
| Names and notes in LabKey | yes, everything | the folder is the lab's own |
| Pictures deleted from the iPad | by hand, in Settings, only those LabKey holds | nothing is lost by a relay failure |
| Language of the relay | Python | the LabKey client library; no screens |

## Plan, in order, with time

| Step | What | Time |
|---|---|---|
| 0 | Owner answers the decisions; the admin asks go out | owner |
| 1 | LabKey: seven lists, file repository on, the layout folder made; checked with one picture and one row by hand | half a day, after the admin |
| 2 | Relay v1: pair, batches, files with resume, complete, status, push to LabKey, the import command; tests against a pretend LabKey; runs on the Mac Studio | 2 days |
| 3 | App: the package rules (what to send, hashes, the project version), the queue on a background session, Settings > Sync (on by default, a pause switch); UI tests | 2 days |
| 4 | End to end on the owner's iPad: pair, scan a room, watch it land; import every pull on the Mac; a build to TestFlight | half a day |
| 5 | The LabKey module with queries, the dashboard, and the 3D room page with its links from the Rooms list and the file browser | 2 days |

Steps 1 and 2 can run while the app work waits; steps 2 and 3 can run side by side (different repositories). The relay gets its own repository, `photographair-relay`, next to the app's, so the app repository stays Swift only.

## What stays out

- No paid cloud AI and no third-party cloud storage: iPad to relay to LabKey only.
- No change to how the scan works or what it saves.
- No deletion on the iPad without the person asking.
- The research share zip stays for testers without a relay.

## The direct path (owner, 2026-10-15: "avoid authed backend services whenever possible, and I don't want auth")

The relay goes away. The app writes straight into the LabKey folder with one service account that can only insert
(the Submitter role: write, never read, never change). Everything the app does is an append, and LabKey queries show
the current state.

| Piece | Direct path |
|---|---|
| The key | the service account's API key, put into the build at build time from the Mac's Keychain (a build setting, never a file in the repository). Anyone with the build can read it out, and all it can do is add |
| Files | WebDAV PUT to `@files/devices/<device>/projects/<project>/rooms/<room>/<kind>/<sha256>.<ext>`. Names are the file's hash, so a second send of the same bytes lands on the same name and a refusal there means "already there". Nothing is ever read back; the app trusts the 201 |
| Pictures | `insertRows` into Pictures, keyed by sha256; a refusal for a duplicate key means done |
| Rooms, Vents, Samplers, Projects | append-only lists `RoomVersions`, `VentVersions`, `SamplerVersions`, `ProjectVersions` (auto key, the ids, `sentAt`); saved queries `Rooms`, `Vents`, `Samplers`, `Projects` show the newest version of each |
| Uploads | the app appends one row per batch it sent |
| Devices | the app appends a row on first launch (device id, name, model, build); there is no gate: an iPad cannot be paused from the server, only by its own Settings switch |
| Dedupe and resume | the app keeps its own record of what it sent (hash, where, when). Big files go whole; a failed send is sent again whole. No parts, since the server cannot be asked what it holds |
| Verification | none from the server; the app logs each answer and Settings shows "N files waiting" from its own record |
| Hosting | nothing to run anywhere |

What it costs against the relay: no server-side check that a file arrived whole, no pause per iPad, no resume of a half-sent world map, and a key in every tester's pocket that can add rows to the lab's lists. What it saves: a service, a host, and every token.

The LabKey side for this path: the four append-only lists and their four queries, made with the owner's folder admin key; the Submitter role on the service account, set by the admin; the Pictures list keyed by sha256 (made new, since the existing list has an auto key). The relay's lists and files stay as they are; the queries read both.
