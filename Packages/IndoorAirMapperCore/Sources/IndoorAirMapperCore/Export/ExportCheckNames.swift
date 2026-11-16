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

    /// Informational and still passing: the check of the scan found small things only. The
    /// room can be used as it is (`ScanFindings`).
    public static let scanNotes = "Notes of the scan check"

    /// Task b102, fix round: the check of the lab's term map. Its name shows on the Export screen, so it
    /// says "term map", never the file's name.
    public static let termMapParses = "Term map parses"
    public static let termMapFailed = "The lab's term map failed validation."

    /// The checks that are shown as a note when they passed. (The name is from before task
    /// 39, when they were shown as warnings.)
    public static let warnings: Set<String> = [
        roomsSkipped, alignmentNotRecorded, alignmentOverridden, alignmentFailsTodaysCheck, alignmentCheckedByOlderRule,
        scanNotes,
    ]

    // The lines of these checks, one for every room.

    public static func alignmentNotRecordedLine(room: String) -> String {
        "Room \(room): the scan has no record of whether its positions line up with the room model."
    }

    public static func alignmentOverriddenLine(room: String) -> String {
        "Room \(room): the room model may not line up with the positions, and you continued anyway."
    }

    public static func alignmentFailsTodaysCheckLine(room: String) -> String {
        "Room \(room): the scan passed when it was made, but by today's check the room model may not line up with the positions."
    }

    public static func alignmentCheckedByOlderRuleLine(room: String) -> String {
        "Room \(room): the scan was checked by an older version of the app, "
            + "so today's check can't say whether its positions line up with the room model."
    }

    /// What the check of the scan found in a room that can be used as it is, in the words of
    /// the scan completion screen.
    public static func scanNotesLine(room: String, findings: [ScanFinding]) -> String {
        "Room \(room): " + findings.compactMap(ScanRules.note(for:)).joined(separator: " ")
    }
}
