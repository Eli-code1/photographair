# CAiMIRA in PhotographAir, and Aranet CO2 sensors

**Replaced in part (marked 2026-11-25, code audit CO2UI-18).** The "Sensors" row on the room screen and "Fetch history"
described below were never kept: since build 73 every CO2 reading is a guided session on the room's CO2 page, which
reads the sensor's log at Stop. See `2026-10-27-co2-placement-check.md` ("Every CO2 reading comes from a guided
session") and the code (`RoomSensorModel`, `CO2Session`). The CAiMIRA parts still describe the port; docs/CAIMIRA.md is
the current account.

Written 2026-10-19 from the owner's note "CAiMIRA Inputs and iPad Sensing Plan" (same day), the CAiMIRA documentation
(models, fitting algorithm, REST API, license pages) and the community record of the Aranet4 Bluetooth interface.

## What CAiMIRA is, in one paragraph
CERN's open model (Apache 2.0, formerly CARA) of airborne infection risk in a room: a well-mixed mass balance of virus
in the air (emission against ventilation, filtering, settling and decay), a short-range jet for face to face, and an
exponential dose response, sampled over uncertain biology. The same mass balance run on CO2 lets it fit the ventilation
rate and the occupants' exhalation from a measured CO2 series: the "CO2 fitting" mode, the one input the iPad cannot
sense and the one that moves the answer most.

## What the app already has, against CAiMIRA's inputs

| CAiMIRA input | Already in the app | How |
|---|---|---|
| Room volume, floor area, ceiling height | yes | RoomPlan geometry (`room-geometry.json`); the export carries it |
| Windows: count, height, width | yes | RoomPlan window surfaces with dimensions |
| Windows and doors open or closed, and when they changed | yes | the opening states log (`opening-states.json`), with times, which is exactly CAiMIRA's "opening regime" |
| Mechanical ventilation present | partly | supply and return vents placed and typed; no flow rate (CO2 fitting replaces it) |
| Location, month, start and end times | yes | the project's site and date, the scan time; Core Location would add coordinates |
| HEPA units | no | could be a note on the room |
| Occupants, activity, masks, infected count, variant, vaccination | no | typed, or defaults; the owner's note proposes camera counting and sound, which stay out of the first version (privacy, and they are heuristics) |
| Indoor temperature, humidity, CO2 series | no | the sensor (below) |

So two thirds of the inputs are there or one tap away, as the owner's note says, and the sensor closes the rest.

## Where the model runs: three ways

| Way | Fits the owner's rules? | Effort |
|---|---|---|
| A self-hosted CAiMIRA REST server (the owner's note) | no: it is an authenticated backend service the lab would run | small |
| The model part ported to Swift inside the app | yes: no service, works offline, results on the room screen | the long-range model and the CO2 fit are NumPy dataclasses in `caimira.calculator.models`; the port is one to two weeks, checked case by case against CAiMIRA's own outputs (its test suite and example form) as the oracle; the short-range jet and Monte Carlo biology follow later or stay out |
| CAiMIRA on the LabKey side | yes for lab reports: a Python report in the folder runs `caimira` over the exported room files and the CO2 rows | needs the server admin to install the package once; nothing in the app |

Pick: the Swift port for what the person sees in the app (a risk number per room with its inputs and their sources), and
the LabKey report for the lab's own analysis across rooms. No service of ours.

## Aranet4 CO2 sensors

Aranet publishes no developer interface, but points developers to the community tools, and the Bluetooth interface is
well documented by them: with "Smart Home integration" on (firmware 1.2.0 or later, set in the Aranet app) the sensor
broadcasts its current reading in its Bluetooth advertisement, and a connection to its service
(`f0cd1400-95da-4f4b-9ac8-aa55d312af0c`) reads the current values (CO2 ppm, temperature, humidity, pressure, battery,
interval) and downloads the stored history. The Python `aranet4` library and the ESPHome and Home Assistant integrations
do exactly this. Core Bluetooth on the iPad can do the same, no account and no cloud.

What the app does with it: a "Sensors" row on the room screen lists Aranet4 units in range; the person picks the one in
the room; the app notes its readings while a camera screen or the room screen is open (from the advertisements, no
connection needed) and, at the end of a session or on "Fetch history", connects once and downloads the sensor's own log,
so the CO2 series covers the whole event even when the iPad was elsewhere. Readings go to `co2-readings.csv` per room
(time, ppm, temperature, humidity, sensor id), into the export, and to an append-only LabKey list `CO2Readings`. The
Aranet Pro base station and Aranet Cloud are not needed. AirGradient (the owner's note) can be added later the same way
over its local HTTP interface.

## Order of work
1. Sensors: Aranet4 over Bluetooth, the readings file, export, the LabKey list. Two to three days.
2. Risk inputs sheet per room: every CAiMIRA input with its value and source (scanned, logged, sensed, default, typed),
   editable where typed. Two days.
3. The model in Swift, the whole of it, not a subset (owner, 2026-10-19: "use models properly"): the long-range
   concentration with its Monte Carlo over the biological parameters and particle sizes, the short-range jet, the CO2
   fitting, dose and probability, each piece checked against the real `caimira` package run on this Mac as the oracle
   (its test suite and example cases, plus cases built from the owner's rooms). A "Risk" tab in Review in 3D with the
   number, the inputs with their sources, and a calm sentence on what it is and is not (as the airflow note). Two to
   three weeks. Needs the CAiMIRA source on this Mac (a clone of the GitLab repository) and the package in a virtual
   environment, both with the owner's say.
4. The LabKey Python report, when the admin installs the package.

Sources: CAiMIRA docs home and model, fitting and REST pages (caimira.docs.cern.ch), the CAiMIRA repository
(gitlab.cern.ch/caimira/caimira), the CO2 fitting paper (cds.cern.ch/record/2898100), the Aranet forum reply on
developer access, the aranet4 Python client write-up (davidhamann.de, 2023), the ESPHome and Homebridge Aranet4
projects.
