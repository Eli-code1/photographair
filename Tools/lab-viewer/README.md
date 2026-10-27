# The lab viewer

`index.html` is one page that shows the rooms in the lab's LabKey folder: a list of the rooms, and for each room a
3D view, a plan from above, its vents and samplers with their facts, its photos and its CO2 sessions. Everything it
needs is inside the one file: no library, no font, no stylesheet, nothing from the internet. The 3D view is drawn by the
file's own WebGL code (no three.js; see "Why no library" below).

## Where to put it

The folder admin uploads it once, in LabKey's file browser of `dho/projects/evirus/photographair`:

1. Make a folder `viewer` at the top of the files.
2. Upload `index.html` into it.
3. Open it at
   `https://dholk.primate.wisc.edu/_webdav/dho/projects/evirus/photographair/@files/viewer/index.html`
   in a browser that is signed in to LabKey.

The app's own account can't upload HTML; this is a step for a person with admin rights. To update the page later,
upload the new file over the old one.

## What it reads

It only reads, with the sign-in the browser already has. It never writes, never deletes, sends no POST and holds no key.

| What | How |
|---|---|
| The rooms | The folder's files over WebDAV: `PROPFIND` (Depth 1) on `devices/`, `devices/<iPad>/projects/`, `.../rooms/` and each room folder; LabKey's `?method=json` listing when PROPFIND isn't answered. |
| A room's files | By name without the hash part, so both layouts work: the relay's plain names (`room.json`, `room-geometry.json`, `annotations.json`, `co2-sessions.json`, `co2-readings.csv`, `photos/<id>.jpg`) and the app's direct sync names (`room/room-geometry.22b98a45e061.json`, `sensor/co2-readings.<hash>.csv`, `photos/001.<hash>.jpg`). When a file is there in several versions, the newest by the server's date wins. |
| The project's name | `project.json` in the project folder, or `project/project.<hash>.json`. |
| Names and counts for the list | `GET /query/dho/projects/evirus/photographair/selectRows.api` for the lists `RoomsLatest`, `Rooms` and `Devices`. A list that isn't there is skipped; the room's own files fill in. |

It never opens the scan pictures (`dataset-frames`), the answered pictures, the world map or the room model, so a room
opens quickly however big it is.

## What it shows

| Part | What |
|---|---|
| Rooms list | Name, project, iPad, scan date, number of vents and samplers. The search box matches any of these words. |
| In 3D | Floor, walls as see-through boxes with a thickness, doors and windows as coloured panels in the walls, furniture as boxes, vents as plates coloured by type (supply blue, return red, exhaust purple, type not known grey) on their surface, samplers as orange balls on a pole with their label. Drag to turn, pinch (or click in the view, then scroll) to zoom, shift-drag or two fingers to move, Reset view to start again. |
| From above | The same room as a plan, turned square to its longest wall, with a 1 m scale. |
| Facts | Hover or tap a vent or a sampler in either view, or in the list beside it. A vent: type, size, area, ceiling or wall, height above the floor, air pattern, the air answer, notes. A sampler: type, height above the floor, nearest vent, supply, return, wall and door. How a vent was found is not shown. |
| CO2 sessions | One chart per session: CO2 per minute, the first 5 minutes of settling shaded grey, each flag shaded in the app's own colour (stuck purple, moved orange, breath pink, missing brown). The minutes are worked out with the app's own rules (`CO2SessionRules`: stuck, moved, breath, missing). Hover a chart for the minute's reading. |
| Photos | The room's photos as thumbnails; tap one to see it large. A browser that can't show HEIC shows the file name instead. |

It works in light and dark, on a laptop, an iPad and a phone.

## Trying it on the Mac

Opened straight from the Finder (`file://`), the page asks for a folder: choose a copy of pulled rooms (the folder that
holds `devices/`, or one iPad's or one project's folder). The browser reads the files; nothing leaves the Mac.

With a local web server it reads a folder through relative paths, for example from this folder:

```bash
python3 -I -m http.server 8791 --bind 127.0.0.1 --directory Tools/lab-viewer
# then open http://127.0.0.1:8791/index.html?local=fixture/
```

`fixture/` is a made-up set: three invented rooms on two invented iPads, one with the relay's names, one with the
direct sync's names (turned 28 degrees, with an older and a newer geometry file), one never scanned. Nothing in it
comes from a real room. `make-fixture.py` writes it (`python3 -I Tools/lab-viewer/make-fixture.py`).

## Why no library

The owner allowed three.js 0.147.0 inlined. The page's own drawing does everything the brief asks (boxes, see-through
walls, picking, orbit, pinch), in about 84 KB with nothing to download, check or keep a licence notice for. If a later
version wants three.js after all, its MIT notice goes at the top of the inlined block and is named here.

## What it holds

No key, no password, no owner data. The page carries a content policy that lets it talk only to the server it was
loaded from, so even a mistake in the page can't reach anywhere else.
