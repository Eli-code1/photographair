import Foundation

/// Check names that mean something beyond "the check named `name` passed or failed" (spec §81).
/// Defined once here so `ExportValidator`, which produces the check, and the Export screen, which
/// needs to recognize it to show a different presentation, can never drift apart.
public enum ExportCheckNames {
    /// Informational and still passing: some rooms listed on the project could not be included in
    /// the archive. The Export screen shows this as a warning, not a green check mark.
    public static let roomsSkipped = "Rooms skipped"
    /// Informational and still passing: a room that was scanned has no scan-alignment.json, so
    /// nobody checked whether its positions line up with its room model. Scans made before the
    /// check existed are like that.
    public static let alignmentNotRecorded = "Scan alignment not recorded"
    /// Informational and still passing: the check found that the room model may not line up
    /// with the positions, and the user continued anyway.
    public static let alignmentOverridden = "Scan alignment overridden"

    /// Informational and still passing: the scan was called aligned when it was made, and
    /// its own numbers speak against that by the rule of today.
    public static let alignmentFailsTodaysCheck = "Scan alignment fails today's check"
    /// Informational and still passing: the scan was called aligned by an older rule, and
    /// its numbers cannot be judged by the rule of today.
    public static let alignmentCheckedByOlderRule = "Scan alignment checked by an older rule"

    /// The checks that are shown as a warning when they passed.
    public static let warnings: Set<String> = [
        roomsSkipped, alignmentNotRecorded, alignmentOverridden, alignmentFailsTodaysCheck, alignmentCheckedByOlderRule,
    ]
}
