import Foundation

/// How the Export screen presents one validation check (spec §81, §133). A failed check is always
/// a failure, even if it happens to carry the reserved "Rooms skipped" name: only a passing check
/// with that exact name is a note rather than an ordinary green check mark.
///
/// Task 39: what was called a warning here is a note. Every such check has passed, and what it
/// says is for information (`AppMessage`). Only a failed check looks like a warning.
public enum ExportChecklistRowStyle: Equatable, Sendable {
    case passed
    case failed
    case note

    public static func style(for check: ExportCheck) -> ExportChecklistRowStyle {
        guard check.passed else { return .failed }
        return ExportCheckNames.warnings.contains(check.name) ? .note : .passed
    }
}
