import Foundation

/// README.txt at the root of every export. It is the first thing a colleague opens, so it says
/// what each file holds, how positions are expressed, and how far each value can be trusted.
enum ExportReadme {
    /// Spec §147, verbatim including its line breaks.
    static let coordinateStatement = """
        Positions are represented in the ARKit world
        coordinate system established during the room
        capture session.

        Units are meters.
        """

    /// No line of the README is longer than this.
    static let lineWidth = 90

    /// Breaks every line of `text` that is longer than `width` at a space. All lines start at
    /// the left edge. Empty lines stay empty. A word longer than `width` stays whole.
    static func wrapped(_ text: String, width: Int = lineWidth) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var lines: [String] = []
            var current = ""
            for word in line.split(separator: " ") {
                if current.isEmpty {
                    current = String(word)
                } else if current.count + 1 + word.count <= width {
                    current += " " + word
                } else {
                    lines.append(current)
                    current = String(word)
                }
            }
            lines.append(current)
            return lines.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    static func text(projectName: String, appVersion: String, exportedAt: Date, ontologyVersion: String? = nil) -> String {
        // Task b102: the lab's term map, when the export carries one.
        let ontologyFiles = ontologyVersion.map { version in
            "OntologyTerms.json    The lab's term map: for each column, field and saved word of this\n"
                + "                      export and of the lab's lists, the term of the lab's ontology\n"
                + "                      (lungfish \(version)) that means the same, with its link and label.\n"
        } ?? ""
        let date = ISO8601DateFormatter().string(from: exportedAt)
        let accuracySection = wrapped(
            ScanAccuracyNotes.exportReadmeSection().replacingOccurrences(of: "Position accuracy\n\n", with: "")
        )
        let title = "\(AppIdentity.name) export"
        return """
            \(title)
            \(String(repeating: "=", count: title.count))

            Project: \(projectName)
            Exported: \(date)
            App version: \(appVersion)

            COORDINATES AND UNITS

            \(coordinateStatement)

            The coordinate system is right-handed with +Y pointing up. Each room was captured in its
            own session, so positions in different rooms are not related to each other.
            Every stored position also comes with its full 4x4 transform: 16 numbers in column-major
            order (the four columns of the matrix one after another; the last column holds x, y, z).
            Dates are ISO 8601 in UTC. Numbers always use "." as the decimal separator.

            FILES

            README.txt            This file.
            manifest.json         Inventory of the export: app version, export time, and for each room
                                  its folder, every file with its size in bytes, whether room.usdz is
                                  present, the geometry source, sampler, HVAC, and photo counts, and
                                  the result of the scan alignment check (see SCAN ALIGNMENT).
                                  Rooms the project lists but whose data was missing are listed under
                                  skippedRooms with the reason.
            project.json          Project name, site, investigator, date, notes, and the list of
                                  rooms.
            hvac-answers.json     The user's answers about vents in the rooms of this project: each
                                  candidate confirmed or rejected, and each vent added by hand, with
                                  the date, the room, the type given, and what the app knew about the
                                  thing (surface, height above the floor, size, grille pattern,
                                  number of sightings, position spread, plane fit, the shape
                                  the app saw it as (rectangle; in answers from before
                                  build 93 also the label of the six-shape vent model:
                                  square, round, slot, floor, wall, or fan), source,
                                  rectangle or detector, the search that saw it first,
                                  seenByDetector, how many sightings were boxes of the
                                  detector, detectorConfidence, its best confidence, 0.5 to 1,
                                  boxSource, where the corners of the detector's boxes came
                                  from (rectangle, a rectangle found inside the box, or
                                  detectorPlane, the box laid on the surface at its center),
                                  the labels Apple's image
                                  recognition gave its picture, and, in answers of build 87 or
                                  before only, ventLook, how much the picture looked like an air
                                  vent to an image model the app no longer carries, from 0 to 1).
                                  answeredDuringScan is true for a candidate
                                  the user dismissed with the X on its outline during the scan,
                                  or answered in the chooser during the scan. For a vent added
                                  by hand it says why the app had not offered it, or that the app
                                  never saw it, and setAsideReason why the room rules had set the
                                  candidate aside. A deleted vent's confirmation is removed.
                                  The app learns from these answers on the iPad only.
                                  countsFrom is the date from which it does ("Forget what was
                                  learned" sets it). Scores themselves are never exported.
            \(ontologyFiles)rooms/<room>/         One folder per room, named from the room name (for example
                                  room-214).
              room.json           Room details entered by the user: number, building, floor,
                                  occupancy, activity, door, window, and HVAC operating state, scan
                                  status, and the room's ID. location is where the iPad was when the
                                  room's last scan started (latitude and longitude in degrees, how
                                  far off it may be in metres, whether the person allowed only an
                                  approximate location, and when). It is absent when not recorded.
              annotations.json    Air samplers, HVAC features, photos, measurements, and reference
                                  points, each with its position, transform, and provenance. Each
                                  sampler also has derivedMetrics (distances to vents, walls, and
                                  doors, height above the floor). A null metric means it could not be
                                  computed from the data available, never zero.
                                  referencePhotoPath of an HVAC feature is the picture of the vent
                                  that the app kept when the vent was confirmed. The path is
                                  relative to the room folder, for example photos/001.heic. It is
                                  null when no picture was kept.
                                  areaSquareMeters is the width times the height of the vent as
                                  recorded, computed by the app. It is absent when a side is not
                                  known.
                                  airAnswer of an HVAC feature is the answer to "Does air come out
                                  of it, or go in?", one of:
                                  airComesOut, airGoesIn, cannotTell, systemOff.
                                  airComesOut is saved as a supply, airGoesIn as a return (an
                                  exhaust for a fan), the other two as type unknown. cannotTell
                                  is the answer "Not sure"; systemOff is no longer asked and is
                                  found only in older files. Absent when the type was not asked
                                  this way.
                                  openings lists the doors and windows the user named or drew
                                  another way (see DOOR AND WINDOW STATES).
              samplers.csv        One row per sampler: room_id, sampler_id, sampler_type, x_m, y_m,
                                  z_m, height_above_floor_m, notes.
                                  height_above_floor_m is the height of the sampler's marked
                                  position above the floor, derived from the room model. It is
                                  not typed in and not measured on the device itself, and it is
                                  empty when the room model has no floor. In annotations.json
                                  the same value is derivedMetrics.heightAboveFloorMeters.
              hvac.csv            One row per HVAC feature: room_id, hvac_id, type, x_m, y_m, z_m,
                                  width_m, height_m, detection_method, user_confirmed,
                                  blows_both_ways (true: air to two opposite sides).
              airflow.json        Airflow settings and, when one was generated, the Estimated Air
                                  Movement (arrow directions and streamline paths). "estimate" is null
                                  when none was generated (see AIRFLOW).
              opening-states.csv  The states of doors and windows and every change of them, one
                                  row per change (see DOOR AND WINDOW STATES).
              opening-states.json The same changes, plus the state of every door and window at
                                  export time.
              vent-moves.json     Every vent moved into the room because it was saved outside the
                                  room model (see VENTS MOVED INTO THE ROOM).
              co2-readings.csv    The readings of the room's CO2 sensor, one row per reading: time,
                                  co2_ppm, temperature_c, humidity_percent, pressure_hpa, sensor_id,
                                  source, session (see CO2 READINGS). The header alone for a room
                                  without a reading.
              co2-sessions.json   The room's guided CO2 sessions with their placement and quality
                                  (see CO2 READINGS). An empty list for a room without one.
              co2-sensor-spot.json Where the CO2 sensor was placed on the screen right after the scan,
                                  before any reading: position (in the scan's numbers), placedAt,
                                  scanCapturedAt, and the reading that started from it (readingID,
                                  readingKeptIt). A spot counts for 24 hours; one found older is
                                  not used (notUsedBecause tooOld, or placedTimeUnknown when its
                                  time is missing or the clock was set back; notUsedAt). Only when
                                  the room has one.
              room.usdz           3D model of the room from the RoomPlan scan. Missing for rooms not
                                  scanned with RoomPlan, or whose model could not be made
                                  (manifest.json says hasUSDZ false).
              room-geometry.json  Walls, doors, windows, openings, floor, and furniture as boxes and
                                  rectangles, present when the room has geometry.
              captured-room.json  The RoomPlan scan result as saved on the iPad, when present.
              captured-room-data.json  Raw RoomPlan capture data, when present.
              scan-alignment.json Result of the check that the room model lines up with positions
                                  from the camera, when present (see SCAN ALIGNMENT).
              world-map.arworldmap  ARKit's map of the room from the scan (an archived ARWorldMap),
                                  when present. The app uses it to find the room again on a later
                                  visit. Only ARKit can read it.
              world-map.json      The mapping status of that map (mapped, extending, limited,
                                  notAvailable), its size, and its number of anchors. limited
                                  and notAvailable: the room may not be found again.
              level-points.json   Points the iPad measured on level surfaces 0.3 to 1.6 m above the
                                  floor (tables, desks, counters, sills), about one every 2 cm, in
                                  the scan's frame like the positions of annotations.json. When
                                  scan-alignment.json has scanFrameOffset, its turn and shift take
                                  these points into the numbers of room-geometry.json. Newer
                                  files also hold floorParts and ceilingParts: points of the floor
                                  (and platforms, steps) and of the ceiling (and lowered parts),
                                  one every 0.2 m (partsGridMeters), for the vent rules. Only in
                                  newer scans, and only when the iPad made a mesh of the room.
              photos/             Reference photographs. annotations.json refers to them by path, for
                                  example photos/001.heic. A photo marked to stay on the iPad is
                                  left out, and nothing in the export mentions it.
              training/           Optional HVAC detection training images with their metadata, only
                                  when training data capture was turned on. Only pairs of a
                                  picture and its .json are exported.

            In the CSV files room_id is the room folder name. The room's permanent ID is in
            room.json and manifest.json. CSV files follow RFC 4180 and are UTF-8. A text field that
            starts with =, +, -, @, a tab, or a carriage return is prefixed with ' so spreadsheet
            apps do not run it as a formula.

            POSITION ACCURACY

            \(accuracySection)

            SCAN ALIGNMENT

            The room model comes from RoomPlan. The positions of samplers and vents come from LiDAR
            raycasts of the AR session. Both should be in the same coordinate system, but a scan can
            come out with its room model turned against the positions. So after every scan the app
            compares the two: it takes positions on walls with the camera and measures how far each
            is from the nearest wall, door, window, or opening of the room model.

            scan-alignment.json holds the result for one room:
              result.sampleCount      Positions on walls that were compared. Counted as what was
                                      seen during the scan, so thousands after a long scan.
              result.agreeingCount    How many of them lie on the room model.
              result.directions       The same two counts for every way that walls face:
                                      facingDegrees (on the floor plan, 0 up to 360), sampleCount,
                                      agreeingCount. Walls that face each other are two
                                      directions.
              result.verdict          aligned: the room model and the positions line up.
                                      suspect: too few positions lie on the room model. The room
                                      model may be turned or shifted against the positions.
                                      insufficientData: too few walls were seen, or the check could
                                      not run, so nothing can be said.
              result.findingKind      small: the walls agree, the scan can be used as it is, also
                                      with a verdict "suspect". serious: do not trust it.
              notChecked              Present when the check did not run, with the reason.
              userOverride            true when the verdict was suspect and the user chose to go on.
              acknowledgedUnchecked   true when the check could not be made and the user chose to
                                      go on.

            manifest.json repeats the result for every room:
              alignmentVerdict                aligned, suspect, insufficientData, or null when the
                                              room has no scan-alignment.json (rooms scanned before
                                              the check existed, and demonstration data).
              alignmentUserOverride           as userOverride above.
              alignmentAcknowledgedUnchecked  as acknowledgedUnchecked above.
              alignmentRuleVersion            the version of the rule that gave alignmentVerdict.
                                              1 for scans that do not say. null without the file.
              alignmentVerdictByCurrentRule   what the numbers of the scan are worth by the rule
                                              of the app that made this export. Never better than
                                              alignmentVerdict. "suspect" where the scan said
                                              "aligned" means its own numbers speak against it.
                                              "insufficientData" where the scan said "aligned"
                                              means it was judged by an older rule and cannot be
                                              judged by this one. Trust this field, not the first.
              alignmentCurrentRuleVersion     the version of the rule that gave that verdict.
              alignmentFindingKind            small, serious, or null when the check found nothing.
                                              With "small" the room can be used as it is.

            A suspect verdict with user override means positions in that room may not line up with
            the room model. The positions are still correct relative to each other. Distances
            between samplers and vents can be used. Distances to walls and doors, and everything
            shown on top of the room model, should not be trusted for that room.

            \(OpeningStateExport.readmeSection)

            \(CO2ReadingsExport.readmeSection)

            \(VentMoveExport.readmeSection)

            AIRFLOW

            Airflow content is a qualitative estimate from a simple software model
            (qualitativeLocalJetAndDraw). It is not a measurement. It contains no air speeds, flow
            rates, or air change rates, and it must not be used as a substitute for measured
            airflow. The sketch assumes the vents are running. A vent marked systemOff is
            omitted. A possible supply jet opens by about 22 degrees, follows surfaces and
            fades with distance. The return or exhaust ring is drawn at one grille width.
            Its radius is a drawing choice. Mixing is unknown throughout the room.
            A scan cannot establish the actual throw, the outdoor share, or a path from a
            supply to a return. The length a line fades over is fifteen times the longer side of
            its vent, 3 to 12 m, a choice for the picture; along a ceiling a line runs on to the
            wall whatever that length. A jet ends at large furniture, where it meets a wall head
            on, and where another supply's jet is the stronger one. Files written before this
            picture say qualitativeFanAndDraw (task 50 to 73, fans of short lines, 1 to 4 m) or
            qualitativePotentialField (before task 50, lines led on to a return); they are
            exported as they were saved, and the app works the picture out again when such a room
            is opened. airflow.json version 4 (task 74) holds the jet picture; versions 1 to 3 are
            worked out again on open.

            airflow.json, under estimate:
              arrows             One or more per vent: where air leaves a supply or enters a return
                                 or exhaust. direction has length 1. lengthMeters, when present,
                                 is only how long the arrow is drawn, never a speed.
              streamlines        Pathways, each a list of points. kind says whether the pathway
                                 leaves a supply or runs into a return or exhaust. termination
                                 says how it ended: throwSpent (its upper throw is used up),
                                 hitWall (a wall head on, or furniture), metAnotherJet, leftRoom,
                                 maximumLength, or stagnated. throwLengthMeters is the length the
                                 line fades over, a picture choice, never a measured throw. Older
                                 files may also have reachedSink, and a driftStartIndex: the point
                                 where their air stream ended and general drift began, counted
                                 from 0.
              drawRings          One per return or exhaust: center, normal, and radiusMeters, the
                                 grille's longer side. Its arrows start on this ring.
              roomAirMixedLabelPosition  Layout anchor for "Mixing unknown". The legacy key
                                 gives no information about whether the room is mixed.
              gridArrows         Only at detail "more". Each arrow follows nearby visible
                                 supply paths within 0.375 m in 3D. Conflicting directions
                                 and blocked arrows are omitted. Older qualitativeJetAndDraw
                                 estimates used a room-wide field filtered in plan view.
              notEstimatedMarks  Points on the floor where the estimate has nothing to say: walls
                                 hide them from every supply, or the influences cancel. The air
                                 there may be still or mixed. Furniture never hides a place.
              lessSurePoints     Points where furniture is on every line from a supply's air:
                                 estimated, one step less sure, not drawn.
              roomNotEstimated   true when fewer than a third of the room could be estimated.
                                 Then there are no marks, and the picture says so in one line.
              ventNotes          Why the picture treats a vent in a special way:
                noPathwayBlocked      A supply without a pathway: it faces into a surface, or
                                      is inside or behind furniture.
                noRoomModel           A supply without a pathway: the room has no scan.
                insideFurniture       A vent inside a closed piece of furniture of the room
                                      model. Its pathways start at the edge of the furniture.
                coveredByFurniture    A supply with furniture over it. Every pathway from it
                                      ends under that furniture, so it is drawn a short way.
                shortWayToOutlet      A return or exhaust within 1.5 m of the supply, in a
                                      straight line with the height in it. Part of its air may
                                      go there without passing through the room.

            PROVENANCE

            Every annotation records how its values were obtained, so observed, user-entered, and
            estimated information are never mixed up.

            placementMethod        How the position was found.
              lidarRaycast         Measured by aiming at a surface with the iPad LiDAR during the
                                   scan.
              visionProjection     Found in the camera image and projected onto the scanned surface.
              manualEntry          Typed in by the user.
              roomModelTap         Placed on the room model: tapped on the saved 3D room model after
                                   the scan, without AR. Only as accurate as the room model.
              fixture              Demonstration data, not from a real room.
            classificationMethod   How the type was decided.
              userConfirmed        Found by the app; the user chose the type.
              aiSuggestedUserConfirmed  The type was suggested by software (see typeSuggestion)
                                   and the user kept it.
              userEntered          Chosen by the user.
              unclassified         Not classified.
            detectionMethod        How the feature was found.
              visionRectangle      Suggested by automatic rectangle detection in the camera image.
              manual               Added by the user.
              notApplicable        Detection does not apply.
                                   An HVAC feature also has a detectionMethod of its own. It is
                                   the detection_method column of hvac.csv, with other values:
                                   visionAutomatic (found by the app in the camera image) or
                                   manual (added by the user).
            detectionConfidence    For HVAC features found automatically: low, medium, or high. This
                                   is a heuristic level from rectangle detection in the camera image
                                   plus room context (height, surface, size, stability).
                                   It is not a probability.
                                   Every automatically found vent was confirmed by a person before
                                   it was saved. null for vents added manually.
            typeSuggestion         For HVAC features found automatically: the vent type the app
                                   suggested when the feature was confirmed, or null when no
                                   suggestion was shown.
                                   The type was suggested by software and confirmed or changed by
                                   a person. The suggestion is not a measurement. suggestedType
                                   and likelihood (likelyVent, unsure, unlikelyVent) are what the
                                   software proposed; confidence is
                                   low, medium, or high, never a probability; source is rules
                                   (built-in rules) or appleIntelligence (the Apple Intelligence
                                   model on the iPad); acceptedByUser is true when the person kept
                                   the suggested type. The saved type is always the person's choice.
            estimated              true when the value is an estimate rather than an observation.
            trackingQualityAtPlacement  AR tracking quality when the position was taken: normal,
                                   limited, notAvailable, or unknown.
            placedAfterRelocalization  true when placed in AR after the app found the room again.
            markedDuringScan       true for a vent whose outline the person tapped during the scan,
                                   saved from the group "Marked during the scan". Missing otherwise.
            detectedBy             For a vent saved from a candidate: source (rectangle or detector,
                                   the vent model), boxSource and candidateID, and broughtUpByTaps
                                   (true when the person's repeated taps on its spot during the
                                   scan brought up its outline). Missing otherwise.
            facing                 For a sampler: who chose the way it faces (suggested,
                                   suggestedThenTurnedByUser, setByUser), or missing.
            frameAlignment         For a position taken with the camera after a position check: how
                                   the frame was lined up then. correction is appliedAndKept (the
                                   walls and floor were measured and the frame moved onto the scan),
                                   appliedAndTakenBack, or none; shiftMeters and turnDegrees are what
                                   the check measured, residualMeters how well the walls fit,
                                   evidence strong or weak, reason the app's word for it. Missing for
                                   positions placed right after the scan, typed in, or tapped on the
                                   room model.
                                   The facing is in the transform: its third column is the front.
            derived                Computed by the app from other stored values (derivedMetrics).
            qualitativeLocalJetAndDraw  The current sketch. Older estimates may still say
                                   qualitativeJetAndDraw, or qualitativeFanAndDraw for files from
                                   task 50 to 73, qualitativePotentialField in one written before
                                   task 50. Airflow provenance always says estimated true and
                                   measured false.
            """
    }
}
