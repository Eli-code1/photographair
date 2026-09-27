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

    static func text(projectName: String, appVersion: String, exportedAt: Date) -> String {
        let date = ISO8601DateFormatter().string(from: exportedAt)
        return """
            Indoor Air Mapper export
            ========================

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
                                  present, the geometry source, and sampler, HVAC, and photo counts.
                                  Rooms the project lists but whose data was missing are listed under
                                  skippedRooms with the reason.
            project.json          Project name, site, investigator, date, notes, and the list of rooms.
            rooms/<room>/         One folder per room, named from the room name (for example room-214).
              room.json           Room details entered by the user: number, building, floor, occupancy,
                                  activity, door, window, and HVAC operating state, scan status, and
                                  the room's ID.
              annotations.json    Air samplers, HVAC features, photos, measurements, and reference
                                  points, each with its position, transform, and provenance. Each
                                  sampler also has derivedMetrics (distances to vents, walls, and
                                  doors, height above the floor). A null metric means it could not be
                                  computed from the data available, never zero.
              samplers.csv        One row per sampler: room_id, sampler_id, sampler_type, x_m, y_m,
                                  z_m, intake_height_m, notes.
              hvac.csv            One row per HVAC feature: room_id, hvac_id, type, x_m, y_m, z_m,
                                  width_m, height_m, detection_method, user_confirmed.
              airflow.json        Airflow settings and, when one was generated, the Estimated Air
                                  Movement (arrow directions and streamline paths). "estimate" is null
                                  when none was generated.
              room.usdz           3D model of the room from the RoomPlan scan. Missing for rooms that
                                  were not scanned with RoomPlan (manifest.json says hasUSDZ false).
              room-geometry.json  Walls, doors, windows, openings, floor, and furniture as boxes and
                                  rectangles, present when the room has geometry.
              captured-room.json  The RoomPlan scan result as saved on the iPad, when present.
              captured-room-data.json  Raw RoomPlan capture data, when present.
              photos/             Reference photographs. annotations.json refers to them by path, for
                                  example photos/001.heic.
              training/           Optional HVAC detection training images with their metadata, only
                                  when training data capture was turned on.

            In the CSV files room_id is the room folder name. The room's permanent ID is in
            room.json and manifest.json. CSV files follow RFC 4180 and are UTF-8. A text field that
            starts with =, +, -, or @ is prefixed with ' so spreadsheet apps do not run it as a formula.

            AIRFLOW

            Airflow content is a qualitative estimate from a simple software model
            (qualitativePotentialField). It is not a measurement. It contains no air speeds, flow
            rates, or air change rates, and it must not be used as a substitute for measured airflow.

            PROVENANCE

            Every annotation records how its values were obtained, so observed, user-entered, and
            estimated information are never mixed up.

            placementMethod        How the position was found.
              lidarRaycast         Measured by aiming at a surface with the iPad LiDAR during the scan.
              visionProjection     Found in the camera image and projected onto the scanned surface.
              manualEntry          Typed in by the user.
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
            detectionConfidence    For HVAC features found automatically: low, medium, or high. This
                                   is a heuristic level from rectangle detection in the camera image
                                   plus room context (height, surface, size, stability).
                                   It is not a probability.
                                   Every automatically found vent was confirmed by a person before
                                   it was saved. null for vents added manually.
            typeSuggestion         For HVAC features found automatically: the vent type the app
                                   suggested when the feature was confirmed, or null when no
                                   suggestion was shown.
                                   The type was suggested by software and confirmed or changed by a person.
                                   The suggestion is not a measurement. suggestedType and likelihood (likelyVent, unsure,
                                   unlikelyVent) are what the software proposed; confidence is
                                   low, medium, or high, never a probability; source is rules
                                   (built-in rules) or appleIntelligence (the Apple Intelligence
                                   model on the iPad); acceptedByUser is true when the person kept
                                   the suggested type. The saved type is always the person's choice.
            estimated              true when the value is an estimate rather than an observation.
            trackingQualityAtPlacement  AR tracking quality when the position was taken: normal,
                                   limited, notAvailable, or unknown.
            derived                Computed by the app from other stored values (derivedMetrics).
            qualitativePotentialField  The airflow model. Airflow provenance always says
                                   estimated true and measured false.
            """
    }
}
