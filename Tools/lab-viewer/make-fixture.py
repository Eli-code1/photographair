"""Writes the made-up test folder fixture/ for the lab viewer.

Nothing here comes from a real room: three invented rooms on two invented iPads, laid out as
the lab's file browser holds them. One room has the plain names of the relay import, one the
names with a hash part of the app's direct sync, one was never scanned.

Run from anywhere: python3 -I Tools/lab-viewer/make-fixture.py
"""

import csv
import hashlib
import io
import json
import math
import os
from datetime import datetime, timedelta, timezone

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "fixture")

DEVICE_A = "0F1E2D3C-AAAA-4000-8000-000000000001"
DEVICE_B = "0F1E2D3C-BBBB-4000-8000-000000000002"
PROJECT_A = "7A000000-0000-4000-8000-0000000000A1"
PROJECT_B = "7B000000-0000-4000-8000-0000000000B1"
ROOM_A = "1A000000-0000-4000-8000-000000000001"
ROOM_B = "1B000000-0000-4000-8000-000000000002"
ROOM_C = "1C000000-0000-4000-8000-000000000003"


def uid(prefix, n):
    return f"{prefix}000000-0000-4000-8000-{n:012d}"


# Matrices: 16 numbers, column major. Columns are the local X, Y, Z axes and the position.

def matrix(x_axis, y_axis, z_axis, pos):
    out = []
    for col in (x_axis, y_axis, z_axis):
        out += [round(col[0], 6), round(col[1], 6), round(col[2], 6), 0.0]
    out += [round(pos[0], 6), round(pos[1], 6), round(pos[2], 6), 1.0]
    return out


def upright(angle, pos):
    """Local X along the ground at `angle` (radians about +Y), local Y up, local Z the normal."""
    c, s = math.cos(angle), math.sin(angle)
    x_axis = (c, 0.0, -s)
    z_axis = (s, 0.0, c)
    return matrix(x_axis, (0.0, 1.0, 0.0), z_axis, pos)


def lying(angle, pos, facing_up):
    """A flat thing: local XY horizontal, local Z up (floor) or down (ceiling vent)."""
    c, s = math.cos(angle), math.sin(angle)
    x_axis = (c, 0.0, -s)
    if facing_up:
        return matrix(x_axis, (-s, 0.0, -c), (0.0, 1.0, 0.0), pos)
    return matrix(x_axis, (s, 0.0, c), (0.0, -1.0, 0.0), pos)


def rotate(px, pz, angle):
    c, s = math.cos(angle), math.sin(angle)
    return (px * c + pz * s, -px * s + pz * c)


def iso(t):
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


class Room:
    """A rectangular room of width w (local x) and depth d (local z), turned by `angle`, its
    floor at `floor_y`, its centre at (cx, cz). Everything is placed in room local metres."""

    def __init__(self, w, d, height, angle, cx, cz, floor_y):
        self.w, self.d, self.h = w, d, height
        self.angle, self.cx, self.cz, self.floor_y = angle, cx, cz, floor_y
        self.surfaces, self.objects = [], []
        self.n = 0

    def world(self, lx, y, lz):
        rx, rz = rotate(lx, lz, self.angle)
        return (self.cx + rx, y, self.cz + rz)

    def next_id(self, prefix):
        self.n += 1
        return uid(prefix, self.n)

    def walls(self):
        w, d, h = self.w, self.d, self.h
        mid = self.floor_y + h / 2
        # (centre x, centre z, angle of the wall's X axis, length). Normals point inwards.
        specs = [
            (0, -d / 2, 0.0, w),
            (w / 2, 0, math.pi / 2, d),
            (0, d / 2, math.pi, w),
            (-w / 2, 0, -math.pi / 2, d),
        ]
        ids = []
        for lx, lz, a, length in specs:
            sid = self.next_id("0A30")
            ids.append((sid, lx, lz, a, length))
            self.surfaces.append({
                "id": sid, "kind": "wall", "confidence": "high",
                "dimensions": {"x": length, "y": h, "z": 0},
                "transform": {"matrix": upright(self.angle + a, self.world(lx, mid, lz))},
            })
        self.surfaces.append({
            "id": self.next_id("0F10"), "kind": "floor", "confidence": "high",
            "dimensions": {"x": w, "y": d, "z": 0},
            "transform": {"matrix": lying(self.angle, self.world(0, self.floor_y, 0), True)},
        })
        return ids

    def in_wall(self, wall, kind, along, bottom, width, height, **extra):
        sid, lx, lz, a, _ = wall
        ox, oz = rotate(along, 0, a)
        entry = {
            "id": self.next_id("0B40"), "kind": kind, "confidence": "medium", "parentID": sid,
            "dimensions": {"x": width, "y": height, "z": 0},
            "transform": {"matrix": upright(self.angle + a, self.world(lx + ox, self.floor_y + bottom + height / 2, lz + oz))},
        }
        entry.update(extra)
        self.surfaces.append(entry)
        return entry

    def box(self, category, lx, lz, sx, sy, sz, turn=0.0):
        self.objects.append({
            "id": self.next_id("0C50"), "category": category, "confidence": "high",
            "dimensions": {"x": sx, "y": sy, "z": sz},
            "transform": {"matrix": upright(self.angle + turn, self.world(lx, self.floor_y + sy / 2, lz))},
        })

    def geometry(self, captured):
        return {
            "schemaVersion": 1, "coordinateUnits": "meters", "source": "roomPlan",
            "capturedAt": iso(captured), "surfaces": self.surfaces, "objects": self.objects,
        }

    def ceiling_vent(self, lx, lz, size):
        pos = self.world(lx, self.floor_y + self.h - 0.01, lz)
        return pos, lying(self.angle, pos, False), {"x": 0.0, "y": -1.0, "z": 0.0}

    def wall_vent(self, wall, along, centre_height):
        _, lx, lz, a, _ = wall
        ox, oz = rotate(along, 0, a)
        pos = self.world(lx + ox, self.floor_y + centre_height, lz + oz)
        m = upright(self.angle + a, pos)
        return pos, m, {"x": m[8], "y": m[9], "z": m[10]}


def vent(n, vtype, placed, width, height, pattern, method, created, **extra):
    pos, m, normal = placed
    entry = {
        "id": uid("0D60", n), "type": vtype,
        "position": {"x": round(pos[0], 4), "y": round(pos[1], 4), "z": round(pos[2], 4)},
        "transform": m, "dischargePattern": pattern, "detectionMethod": method,
        "detectionConfidence": "high" if method == "visionAutomatic" else None,
        "userConfirmed": True, "referencePhotoPath": None, "typeSuggestion": None,
        "createdAt": iso(created), "updatedAt": iso(created), "provenance": "observed",
        "surfaceNormal": normal,
    }
    if width is not None:
        entry["widthMeters"] = width
        entry["heightMeters"] = height
        entry["areaSquareMeters"] = round(width * height, 4)
    entry.update(extra)
    return entry


def sampler(n, label, stype, pos, floor_y, created, metrics, notes=None):
    entry = {
        "id": uid("0E70", n), "samplerID": label, "samplerType": stype,
        "position": {"x": round(pos[0], 4), "y": round(pos[1], 4), "z": round(pos[2], 4)},
        "transform": matrix((1, 0, 0), (0, 1, 0), (0, 0, 1), pos),
        "createdAt": iso(created), "updatedAt": iso(created), "provenance": "observed",
        "derivedMetrics": dict({"provenance": "derived", "heightAboveFloorMeters": round(pos[1] - floor_y, 3)}, **metrics),
    }
    if notes:
        entry["notes"] = notes
    return entry


def annotations(room_id, name, samplers, hvac, photos):
    return {
        "schemaVersion": 1, "coordinateUnits": "meters",
        "coordinateSystem": "ARKit world space of the room capture session: right-handed, +Y up, meters",
        "roomID": room_id, "roomName": name, "samplers": samplers, "hvac": hvac,
        "photos": photos, "measurements": [], "referencePoints": [],
    }


def room_json(room_id, project_id, name, folder, scanned, created, **extra):
    entry = {
        "schemaVersion": 1, "id": room_id, "projectID": project_id, "name": name, "folder": folder,
        "doorState": "closed", "windowState": "closed", "hvacOperatingState": "on",
        "scanStatus": "complete" if scanned else "notScanned",
        "createdAt": iso(created), "updatedAt": iso(scanned or created),
    }
    if scanned:
        entry["geometrySource"] = "roomPlan"
        entry["scanCompletedAt"] = iso(scanned)
    entry.update(extra)
    return entry


def photo(text, colour):
    image = Image.new("RGB", (480, 360), colour)
    draw = ImageDraw.Draw(image)
    for i in range(0, 480, 40):
        draw.line([(i, 0), (i + 120, 360)], fill=tuple(min(255, c + 25) for c in colour), width=6)
    draw.rectangle([20, 290, 460, 340], fill=(255, 255, 255))
    draw.text((32, 305), text, fill=(30, 30, 30))
    buffer = io.BytesIO()
    image.save(buffer, "JPEG", quality=70)
    return buffer.getvalue()


def co2_rows(start, minutes, sensor, session, base, rise, events):
    """One reading a minute, the history copy, plus a live copy now and then (the page keeps one)."""
    rows = []
    temp, pressure = 21.4, 985.2
    for m in range(minutes):
        if m in events.get("gap", ()):
            continue
        co2 = base + rise * m / minutes + 6 * math.sin(m / 3.0)
        if m in events.get("breath", {}):
            co2 += events["breath"][m]
        t = temp + (2.4 if m >= events.get("moved", 10 ** 6) else 0) + 0.05 * math.sin(m / 7.0)
        when = start + timedelta(seconds=m * 60 + 20)
        row = [iso(when), int(round(co2)), f"{t:.2f}", f"{41.0 + 0.1 * (m % 5):.1f}", f"{pressure:.1f}", sensor, "history", session]
        rows.append(row)
        if m % 17 == 3:
            live = list(row)
            live[0] = iso(when + timedelta(seconds=9))
            live[6] = "live"
            rows.append(live)
    return rows


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


def jbytes(obj):
    return (json.dumps(obj, indent=2, sort_keys=True) + "\n").encode()


def hashed(name, data):
    stem, ext = name.rsplit(".", 1)
    return f"{stem}.{hashlib.sha256(data).hexdigest()[:12]}.{ext.lower()}"


def csv_bytes(header, rows):
    buffer = io.StringIO()
    writer = csv.writer(buffer, lineterminator="\n")
    writer.writerow(header)
    writer.writerows(rows)
    return buffer.getvalue().encode()


CO2_HEADER = ["time", "co2_ppm", "temperature_c", "humidity_percent", "pressure_hpa", "sensor_id", "source", "session"]


def main():
    # Files are written over in place; nothing is deleted. Hashed names change with their bytes,
    # so after an edit here, empty fixture/ by hand before running this again.
    day = datetime(2026, 9, 14, 13, 5, 0, tzinfo=timezone.utc)

    # Room A: relay import names, square to the scan, floor 1.35 m below where the scan began.
    a = Room(6.0, 4.5, 2.7, 0.0, 1.2, -2.0, -1.35)
    wa = a.walls()
    a.in_wall(wa[0], "door", -2.0, 0.0, 0.92, 2.05, doorIsOpen=False)
    a.in_wall(wa[2], "window", -1.2, 0.9, 1.4, 1.2)
    a.in_wall(wa[2], "window", 1.4, 0.9, 1.4, 1.2)
    a.in_wall(wa[1], "opening", 0.8, 0.0, 1.2, 2.1)
    a.box("table", 0.3, 0.2, 2.4, 0.74, 1.0)
    for i, lx in enumerate((-0.6, 0.3, 1.2)):
        a.box("chair", lx, -0.55, 0.48, 0.86, 0.5)
        a.box("chair", lx, 0.95, 0.48, 0.86, 0.5, turn=math.pi)
    a.box("storage", -2.6, 1.6, 0.6, 1.9, 1.0)
    a.box("sofa", -2.4, -1.4, 0.9, 0.8, 1.8, turn=math.pi / 2)
    hvac_a = [
        vent(1, "supply", a.ceiling_vent(-1.2, 0.0, 0.6), 0.6, 0.6, "fourWay", "visionAutomatic", day),
        vent(2, "supply", a.ceiling_vent(1.6, 0.4, 0.6), 0.6, 0.6, "fourWay", "visionAutomatic", day,
             airAnswer="airComesOut"),
        vent(3, "returnAir", a.wall_vent(wa[3], 0.5, 0.35), 0.9, 0.3, "linear", "manual", day,
             notes="Behind the sofa, partly blocked."),
    ]
    floor_a = a.floor_y
    samplers_a = [
        sampler(1, "AE-104", "Apollo", a.world(0.3, floor_a + 0.74 + 0.25, 0.2), floor_a, day,
                {"nearestVentMeters": 1.1, "nearestSupplyMeters": 1.1, "nearestReturnMeters": 3.3,
                 "nearestWallMeters": 1.9, "nearestDoorMeters": 2.9}),
        sampler(2, "AE-105", "Apollo", a.world(2.3, floor_a + 1.2, -1.5), floor_a, day,
                {"nearestVentMeters": 1.9, "nearestSupplyMeters": 1.9, "nearestReturnMeters": None,
                 "nearestWallMeters": 0.6, "nearestDoorMeters": None}, notes="On the tripod by the window."),
    ]
    photos_a = [
        {"id": uid("0F80", 1), "path": "photos/001.jpg", "category": "roomOverview", "capturedAt": iso(day)},
        {"id": uid("0F80", 2), "path": "photos/002.jpg", "category": "sampler", "capturedAt": iso(day), "note": "AE-104 on the table"},
        {"id": uid("0F80", 3), "path": "photos/003.jpg", "category": "hvac", "capturedAt": iso(day)},
    ]
    folder_a = os.path.join(OUT, "devices", DEVICE_A, "projects", PROJECT_A, "rooms", ROOM_A)
    write(os.path.join(OUT, "devices", DEVICE_A, "projects", PROJECT_A, "project.json"), jbytes({
        "schemaVersion": 1, "id": PROJECT_A, "name": "Fixture School", "site": "Made-up Hall",
        "investigator": "Test Person", "date": iso(day)}))
    write(os.path.join(folder_a, "room.json"), jbytes(room_json(
        ROOM_A, PROJECT_A, "Seminar room 3", "seminar-room-3", day + timedelta(minutes=12), day,
        building="Made-up Hall", floor="2", roomNumber="214", approximateOccupancy=12)))
    write(os.path.join(folder_a, "room-geometry.json"), jbytes(a.geometry(day + timedelta(minutes=12))))
    write(os.path.join(folder_a, "annotations.json"), jbytes(annotations(ROOM_A, "Seminar room 3", samplers_a, hvac_a, photos_a)))
    colours = [(70, 120, 140), (140, 110, 80), (90, 90, 130)]
    for i, p in enumerate(photos_a):
        write(os.path.join(folder_a, "photos", f"{i + 1:03d}.jpg"), photo(f"Made-up photo {i + 1}, {p['category']}", colours[i]))

    s1_start = day + timedelta(minutes=20)
    s2_start = day + timedelta(hours=3)
    rows = co2_rows(s1_start, 95, "Aranet4 00000", uid("5E55", 1), 640, 260, {
        "breath": {30: 120, 31: 260, 32: 180, 33: 60}, "moved": 62, "gap": (75, 76)})
    rows += co2_rows(s2_start, 25, "Aranet4 00000", uid("5E55", 2), 700, 30, {})
    sessions = {"schemaVersion": 1, "sessions": [
        {"id": uid("5E55", 1), "roomID": ROOM_A, "sensorID": "Aranet4 00000", "purpose": "spot-reading",
         "startedAt": iso(s1_start), "stoppedAt": iso(s1_start + timedelta(minutes=95)),
         "logReadAt": iso(s1_start + timedelta(minutes=96)), "sensorIntervalSeconds": 60,
         "placement": {"position": samplers_a[0]["position"], "heightMeters": 0.99},
         "notes": "Class in session from minute 10.",
         "quality": {"minutesRun": 95, "settling": 5, "kept": 82, "flagged": 8, "stuck": 0, "moved": 2, "breath": 4, "gap": 2}},
        {"id": uid("5E55", 2), "roomID": ROOM_A, "sensorID": "Aranet4 00000", "purpose": "spot-reading",
         "startedAt": iso(s2_start), "stoppedAt": iso(s2_start + timedelta(minutes=25)),
         "logReadAt": iso(s2_start + timedelta(minutes=26)), "sensorIntervalSeconds": 60,
         "placement": {"heightMeters": 1.1},
         "quality": {"minutesRun": 25, "settling": 5, "kept": 20, "flagged": 0, "stuck": 0, "moved": 0, "breath": 0, "gap": 0}},
    ]}
    write(os.path.join(folder_a, "co2-sessions.json"), jbytes(sessions))
    write(os.path.join(folder_a, "co2-readings.csv"), csv_bytes(CO2_HEADER, rows))

    # Room B: direct sync names, turned 28 degrees, with an older and a newer geometry file.
    day_b = datetime(2026, 10, 2, 9, 40, 0, tzinfo=timezone.utc)
    b = Room(4.2, 3.4, 2.5, math.radians(28), -0.6, 1.1, -1.25)
    wb = b.walls()
    b.in_wall(wb[1], "door", 0.9, 0.0, 0.86, 2.0, doorIsOpen=True)
    b.in_wall(wb[3], "window", 0.0, 1.0, 1.8, 1.1)
    b.box("bed", -0.9, 0.4, 1.4, 0.55, 2.0, turn=math.pi / 2)
    b.box("storage", 1.6, -1.35, 1.0, 0.8, 0.5)
    b.box("table", 1.5, 1.0, 0.8, 0.72, 0.6)
    hvac_b = [
        vent(11, "exhaust", b.ceiling_vent(1.5, 1.2, 0.3), 0.3, 0.3, "custom", "manual", day_b),
        vent(12, "unknown", b.wall_vent(wb[0], -1.2, 2.2), None, None, "unknown", "visionAutomatic", day_b,
             airAnswer="cannotTell"),
        vent(13, "supply", b.wall_vent(wb[2], 0.6, 2.25), 0.5, 0.15, "linear", "visionAutomatic", day_b),
    ]
    samplers_b = [sampler(21, "BX-1", "Apollo", b.world(1.5, b.floor_y + 0.72 + 0.2, 1.0), b.floor_y, day_b,
                          {"nearestVentMeters": 1.4, "nearestSupplyMeters": 1.6, "nearestReturnMeters": None,
                           "nearestWallMeters": 0.6, "nearestDoorMeters": 1.0})]
    photos_b = [{"id": uid("0F80", 21), "path": "photos/001.jpg", "category": "doorway", "capturedAt": iso(day_b)}]
    folder_b = os.path.join(OUT, "devices", DEVICE_B, "projects", PROJECT_B, "rooms", ROOM_B)
    project_b = jbytes({"schemaVersion": 1, "id": PROJECT_B, "name": "Fixture Homes", "site": "House 9"})
    write(os.path.join(OUT, "devices", DEVICE_B, "projects", PROJECT_B, "project", hashed("project.json", project_b)), project_b)
    files_b = {
        "room.json": jbytes(room_json(ROOM_B, PROJECT_B, "Bedroom upstairs", "bedroom-upstairs", day_b, day_b, building="House 9")),
        "annotations.json": jbytes(annotations(ROOM_B, "Bedroom upstairs", samplers_b, hvac_b, photos_b)),
        "co2-sessions.json": jbytes({"schemaVersion": 1, "sessions": []}),
    }
    old_geometry = Room(4.0, 3.0, 2.5, 0.0, 0, 0, -1.25)
    old_geometry.walls()
    files_b["room-geometry.json"] = jbytes(b.geometry(day_b))
    old_bytes = jbytes(old_geometry.geometry(day_b - timedelta(minutes=30)))
    old_path = os.path.join(folder_b, "room", hashed("room-geometry.json", old_bytes))
    write(old_path, old_bytes)
    old_time = (day_b - timedelta(minutes=30)).timestamp()
    os.utime(old_path, (old_time, old_time))
    for name, data in files_b.items():
        write(os.path.join(folder_b, "room", hashed(name, data)), data)
    write(os.path.join(folder_b, "sensor", hashed("co2-readings.csv", csv_bytes(CO2_HEADER, []))), csv_bytes(CO2_HEADER, []))
    pic = photo("Made-up photo, doorway", (120, 140, 100))
    write(os.path.join(folder_b, "photos", hashed("001.jpg", pic)), pic)
    write(os.path.join(folder_b, "dataset-frames", hashed("frame-0001.jpg", pic)), pic)

    # Room C: never scanned, only its own facts.
    folder_c = os.path.join(OUT, "devices", DEVICE_B, "projects", PROJECT_B, "rooms", ROOM_C)
    room_c = jbytes(room_json(ROOM_C, PROJECT_B, "Kitchen", "kitchen", None, day_b, notes="Scan next visit."))
    write(os.path.join(folder_c, "room", hashed("room.json", room_c)), room_c)
    ann_c = jbytes(annotations(ROOM_C, "Kitchen", [], [], []))
    write(os.path.join(folder_c, "room", hashed("annotations.json", ann_c)), ann_c)
    print("fixture written to", OUT)


if __name__ == "__main__":
    main()
