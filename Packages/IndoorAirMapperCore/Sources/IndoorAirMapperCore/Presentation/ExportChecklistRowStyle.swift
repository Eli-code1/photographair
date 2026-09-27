import Foundation

/// How the Export screen presents one validation check (spec §81, §133). A failed check is always
/// a failure, even if it happens to carry the reserved "Rooms skipped" name: only a passing check
/// with that exact name is a warning rather than an ordinary green check mark.
public enum ExportChecklistRowStyle: Equatable, Sendable {
    case passed
    case failed
    case warning

    public static func style(for check: ExportCheck) -> ExportChecklistRowStyle {
        guard check.passed else { return .failed }
        return ExportCheckNames.warnings.contains(check.name) ? .warning : .passed
    }
}
