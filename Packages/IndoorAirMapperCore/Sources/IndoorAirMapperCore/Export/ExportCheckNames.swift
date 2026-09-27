import Foundation

/// Check names that mean something beyond "the check named `name` passed or failed" (spec §81).
/// Defined once here so `ExportValidator`, which produces the check, and the Export screen, which
/// needs to recognize it to show a different presentation, can never drift apart.
public enum ExportCheckNames {
    /// Informational and still passing: some rooms listed on the project could not be included in
    /// the archive. The Export screen shows this as a warning, not a green check mark.
    public static let roomsSkipped = "Rooms skipped"
}
