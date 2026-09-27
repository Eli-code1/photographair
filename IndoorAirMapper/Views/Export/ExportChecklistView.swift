import SwiftUI
import IndoorAirMapperCore

/// One row per validation check (spec §81, §133). A passing check that still carries a detail
/// (for example "Rooms skipped") is shown as a warning, not a green check mark, so a researcher
/// does not mistake a partial export for a complete one.
struct ExportChecklistView: View {
    let checks: [ExportCheck]

    /// Task 9 may add a check with this exact name whose `passed` is true but which still needs a
    /// warning presentation, because it lists rooms the export left out.
    private static let warningCheckName = "Rooms skipped"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
                row(for: check)
            }
        }
        .accessibilityIdentifier("export.checklist")
    }

    private func row(for check: ExportCheck) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: iconName(for: check))
                .foregroundStyle(iconColor(for: check))
            VStack(alignment: .leading, spacing: 2) {
                Text(check.name)
                if let detail = check.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func isWarning(_ check: ExportCheck) -> Bool {
        check.name == Self.warningCheckName
    }

    private func iconName(for check: ExportCheck) -> String {
        if isWarning(check) { return "exclamationmark.triangle.fill" }
        return check.passed ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    private func iconColor(for check: ExportCheck) -> Color {
        if isWarning(check) { return .orange }
        return check.passed ? .green : .red
    }
}
