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

    /// The control that sets how many pathways are drawn. It never names a number.
    public static let detailLabel = "Detail"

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
