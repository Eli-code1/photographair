import SwiftUI
import IndoorAirMapperCore

/// One row per validation check (spec §81, §133). Classification (pass, fail, or warning) is decided
/// by the package's `ExportChecklistRowStyle`, not by comparing strings here, so the Export screen
/// and the validator that produces the checks can never drift apart on what "Rooms skipped" means.
struct ExportChecklistView: View {
    let checks: [ExportCheck]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
                row(for: check)
            }
        }
        .accessibilityIdentifier("export.checklist")
    }

    private func row(for check: ExportCheck) -> some View {
        let style = ExportChecklistRowStyle.style(for: check)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: iconName(for: style))
                .foregroundStyle(iconColor(for: style))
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

    private func iconName(for style: ExportChecklistRowStyle) -> String {
        switch style {
        case .passed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    private func iconColor(for style: ExportChecklistRowStyle) -> Color {
        switch style {
        case .passed: return .green
        case .failed: return .red
        case .warning: return .orange
        }
    }
}
