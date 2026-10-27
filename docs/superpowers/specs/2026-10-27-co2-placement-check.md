# CO2 placement check in PhotographAir

Written 2026-10-27 from "CO2-Informed Air Sampler Placement: Field Protocol" (Hailey, 2026-10-23), for the owner to
correct before anything is built. The protocol's own words for what this is: CO2-informed placement and room-mixing
screening, never "where viruses gather". The app says the same.

## What the app already has, step by step

| Protocol step | What exists today | What is missing |
|---|---|---|
| 0 Objective | nothing | a four-choice question per room (representative, occupant exposure, source-focused, airflow), saved with the room |
| 1 Colocation | the Aranet4 reader (task 82) finds sensors in range from their broadcasts, no connection needed, and fetches their own log | several sensors at once in one session, side by side; the mean offset per sensor against a reference; the acceptance verdict (under 20, 20 to 50, over 50 ppm or drifting); an outdoor reading check (400 to 450 ppm) |
| 2 Map the room | the scan gives the room's size and ceiling height; vents placed and typed; doors and windows with their open or closed log; samplers placed in 3D | candidate locations as numbered markers (like samplers), each with a sensor assigned; the reference location marked |
| 3 Routine screen | CO2 readings saved per room in `co2-readings.csv` | readings tagged by location role (reference, candidate 1, 2, ...), the offset applied, and per candidate the typical difference and whether the traces move together (correlation of the minute-to-minute changes), with the protocol's verdict table, including "low and near a supply vent: fresh supply air, not representative" from the vent positions the scan already has |
| 4 Decay test | the CAiMIRA port (part 1 in; the CO2 fit is part 2) | a guided decay: mark "everyone left" with the door sign reminder, the app fits C(t) = C_inf + (C0 - C_inf) e^(-kt) with C_inf free, skips the first 4 minutes, uses a 60 to 150 minute window, and flags the four quality failures; optional build-up cross-check from volume and occupancy |
| 5 Placement and duration | the placement guidance already proposes where a sampler stands | the choice read from the objective and the screen; the minimum sample duration from the fitted air changes per hour (the protocol's table) |
| Placement record | the export and the LabKey sync | the record as a form the app fills almost entirely itself (room, size, vents, doors, monitors, offset, candidates, verdicts, ACH, final location, height, distance to nearest occupant and vent, duration, limitations), exported as a file and as a row in a new LabKey list, with the CO2 time series attached |

So the app can do nearly the whole protocol, and fill most of the record without typing: size, vents, doors and the
distances come from the scan; the CO2 numbers come from the sensors.

## How it would look to a person

A "CO2 check" row on the room screen, next to the CO2 sensor row, that walks the steps:

1. Pick the objective (one tap).
2. Colocation: "Put all the sensors together." The screen lists every Aranet4 in range with its live reading and a
   running offset; after 30 minutes it says "Ready" or "These two disagree by 64 ppm: check them before comparing
   rooms". An outdoor check is a button.
3. Place the reference and the candidates in the room with the camera, as samplers are placed; each gets a sensor.
4. Screen: leave the sensors logging during normal use, at least 2 hours. Fetch history pulls each sensor's log. The
   screen shows per candidate "Moves with the room, 30 ppm apart: fine for a representative sample" and so on.
5. Optional decay test with its timer and its quality line.
6. The suggested sampler spot and the minimum run time, then the record, sent with the room.

## Facts to confirm on a real sensor
- The Aranet4 logs at 1, 2, 5 or 10 minutes; the protocol needs 1 minute. The community client can set the interval
  over Bluetooth; the app would offer "Set to 1 minute" for each sensor in the colocation step.
- Several Aranet4 units broadcast at once and the iPad reads them together: expected from the broadcast format, to be
  proved with two units.

## Order of work, if you say go
| Part | What | Time |
|---|---|---|
| A | several sensors per session, roles, the colocation offset and verdict, the 1-minute interval, the outdoor check | 3 days |
| B | candidate markers placed with the camera, the screen's comparison and verdicts, vent proximity | 3 days |
| C | the decay test and its fit with quality flags (sharing code with the CAiMIRA CO2 fit) | 2 days |
| D | the placement and duration suggestion, the record, export and a LabKey list | 2 days |

Every rule in the package with tests, the thresholds as named constants (the protocol says they will be revised after
the validation rooms), checked in the simulator, and the sensor part on a real Aranet4 before it ships.
