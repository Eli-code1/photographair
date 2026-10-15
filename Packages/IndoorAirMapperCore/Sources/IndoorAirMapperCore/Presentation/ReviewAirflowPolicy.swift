import Foundation

/// Fixed wording for the airflow estimate in the 3D review. None of it may ever contain a speed,
/// flow rate, or air change rate (spec §57, §67).
public enum ReviewAirflowText {
    public static let heading = "Estimated Air Movement"
    /// Design D (review D, J31, J32): no alert before the airflow; the legend over the room says in
    /// one line that it is an estimate, and the fold keeps the rest.
    public static let legend = "Estimated air movement."
    /// J4, J33: the one switch, in the Airflow tab only.
    public static let showSwitch = "Show airflow"
    public static let failureNote = "Estimated Air Movement could not be shown for this room. Everything else in the review still works."
    public static let noVentsNote = "Add a supply, return, or exhaust vent to see Estimated Air Movement."

    /// Task 74: the three things the picture draws. A supply's air as a long jet that follows the surfaces it
    /// meets and fades with distance, a return's or exhaust's short draw in a dotted ring, and the room air
    /// called mixed where no jet passes.
    public static let airStreamLegend = "Air from a supply: strong near the vent, fading as it goes. The app does not know how far it carries."
    public static let returnDrawLegend = "Dotted ring: a return or exhaust draws air only from about this close."
    public static let roomAirMixedLegend = "Room air: mixed. Where no line passes, the app does not know which way the air goes."
    /// Task 50, point 7: the short words on the picture, the size of a vent's label. The full line is in the legend.
    public static let roomAirMixedPictureLabel = "Room air: mixed"

    /// Beside the light dotted floor marks, and a reminder that the picture is incomplete.
    public static let notEstimatedLegend = "Not estimated here. Air may be still or mixed."
    public static let noLineLegend = "No line does not mean no air movement."
    /// The owner's own words (2026-10-15), under the Show airflow switch and at the end of the legend.
    public static let estimateNotice = "Airflow is an estimation. PhotographAir does not capture enough datapoints for true CFD. Please take the output under advisement."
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
    /// legend of today. Task 68: and for version 2, whose marks were drawn behind furniture. Task 74: and for
    /// version 3, whose fans were 1 to 4 m short. Nothing is lost: the
    /// settings stay, and the picture is cheap to make. While it is made the review shows "Estimating" and no old
    /// picture.
    public static func recomputesWhenOpened(_ document: AirflowDocument) -> Bool {
        true
    }

    public static func isAvailable(flags: FeatureFlags) -> Bool {
        flags.qualitativeAirflow
    }

    /// Design D (review D, L5, J33): the supply's lines are always drawn; Less draws fewer of them.
    /// An older file that hid them (`showStreamlines` false) shows them again.
    public static func includesStreamlines(_ settings: AirflowSettings) -> Bool {
        true
    }

    /// Switching airflow on shows it at once (no alert, J31). `disclaimerAcknowledged` is still
    /// written, so the file says the estimate was shown, as it did before.
    public static func switchedOn(_ settings: AirflowSettings) -> AirflowSettings {
        var updated = settings
        updated.disclaimerAcknowledged = true
        updated.isEnabled = true
        return updated
    }
}
