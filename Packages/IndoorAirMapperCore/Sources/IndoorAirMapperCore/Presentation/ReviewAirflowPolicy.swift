import Foundation

/// Fixed wording for the airflow estimate in the 3D review. None of it may ever contain a speed,
/// flow rate, or air change rate (spec §57, §67).
public enum ReviewAirflowText {
    /// Spec §59, verbatim, with the spec's hard line breaks joined into sentences.
    public static let disclaimerTitle = "ESTIMATED AIR MOVEMENT"
    public static let disclaimerMessage = "This visualization is a qualitative estimate based on room geometry and annotated HVAC locations.\n\nIt is not a measurement of airflow speed or ventilation rate."
    public static let continueButton = "Continue"

    public static let heading = "Estimated Air Movement"
    public static let legend = "Qualitative estimate. Not a measurement of airflow speed or ventilation rate."
    public static let failureNote = "Estimated Air Movement could not be shown for this room. Everything else in the review still works."
    public static let noVentsNote = "Add a supply, return, or exhaust vent to see Estimated Air Movement."

    /// Task 50: the three things the picture draws. A supply's air as a fan that fades out, a return's or
    /// exhaust's short draw in a dotted ring, and the rest of the room called mixed.
    public static let airStreamLegend = "Air from a supply. It fades out: the app does not know how far it goes."
    public static let returnDrawLegend = "Dotted ring: a return or exhaust draws air only from about this close."
    public static let roomAirMixedLegend = "Room air: mixed. The app does not know which way the air goes here."
    /// Task 50, point 7: the short words on the picture, the size of a vent's label. The full line is in the legend.
    public static let roomAirMixedPictureLabel = "Room air: mixed"

    /// Beside the light dotted floor marks, and a reminder that the picture is incomplete.
    public static let notEstimatedLegend = "Not estimated here. Air may be still or mixed."
    public static let noLineLegend = "No line does not mean no air movement."
    /// Task 68: shown instead of a field of marks when fewer than a third of the room could be estimated.
    /// A calm line (`AppMessage.reviewAirNotEstimated`, should know).
    public static let roomNotEstimatedLine = "Air in this room could not be estimated from the vents placed."
    /// Shown when the room has a supply: whether its air is warm or cool changes where it goes, and the app is not told.
    public static let temperatureLegend = "Warm air rises, cool air stays low. The app does not know which it is."

    /// The control that sets how many pathways are drawn. It never names a number.
    public static let detailLabel = "Detail"

    /// Shown under the vent's name in the Airflow tab.
    public static func noteText(_ kind: AirflowVentNoteKind) -> String {
        switch kind {
        case .noPathwayBlocked:
            return "No path could be drawn from this supply: it faces into a surface, or it is inside or behind furniture in the room model."
        case .noPathwayOutsideRoom:
            return "No path could be drawn from this supply: it is outside the room model. Check its position in the HVAC list."
        case .noRoomModel:
            return "No path could be drawn from this supply: the room has no scan to trace paths in."
        case .movedOntoRoomSurface:
            return "This vent is just outside the room model, so the estimate treats it as on the nearest wall or floor. Its saved position is unchanged."
        case .insideFurniture:
            return "This vent is drawn inside furniture in the room model. Its path starts at the furniture's edge."
        case .coveredByFurniture:
            return "The air from this supply is drawn only a short way, because furniture covers the vent."
        case .shortWayToOutlet:
            return "A return or exhaust is close to this supply. Part of its air may go there without passing through the room."
        }
    }

    public static func detailTitle(_ detail: AirflowDetail) -> String {
        switch detail {
        case .less: return "Less"
        case .normal: return "Normal"
        case .more: return "More"
        }
    }
}

/// When the airflow estimate may be offered, asked for, and computed (spec §59, §92, D10).
public enum ReviewAirflowPolicy {
    /// Whether opening the room works the estimate out again. Task 55 (review B, I3): always, also for an
    /// estimate of an older kind (airflow.json version 1), whose pathways led to a return and do not match the
    /// legend of today. Task 68: and for version 2, whose marks were drawn behind furniture. Nothing is lost: the
    /// settings stay, and the picture is cheap to make. While it is made the review shows "Estimating" and no old
    /// picture.
    public static func recomputesWhenOpened(_ document: AirflowDocument) -> Bool {
        true
    }

    public static func isAvailable(flags: FeatureFlags) -> Bool {
        flags.qualitativeAirflow
    }

    /// The disclaimer is shown the first time airflow is switched on for a room, then remembered in airflow.json.
    public static func needsDisclaimer(_ settings: AirflowSettings) -> Bool {
        !settings.disclaimerAcknowledged
    }

    public static func includesStreamlines(flags: FeatureFlags, settings: AirflowSettings) -> Bool {
        flags.airflowStreamlines && settings.showStreamlines
    }

    public static func acknowledgedAndEnabled(_ settings: AirflowSettings) -> AirflowSettings {
        var updated = settings
        updated.disclaimerAcknowledged = true
        updated.isEnabled = true
        return updated
    }
}
