import SwiftUI
import IndoorAirMapperCore

/// One row per validation check (spec §81, §133). Classification (pass, fail, or warning) is decided
/// by the package's `ExportChecklistRowStyle`, not by comparing strings here, so the Export screen
/// and the validator that produces the checks can never drift apart on what "Rooms skipped" means.
///
/// Task 35: one line first ("Checked" since design E, "2 checks failed"), the list on request. It opens
/// by itself only when a check failed (`ExportChecklistSummary`).
struct ExportChecklistView: View {
    let checks: [ExportCheck]
    @State private var showsList: Bool

    init(checks: [ExportCheck]) {
        self.checks = checks
        _showsList = State(initialValue: ExportChecklistSummary.opensByItself(checks))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let failed = ExportChecklistSummary.opensByItself(checks)
            HStack(spacing: 8) {
                Image(systemName: failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(failed ? Color.red : Color.green)
                    .accessibilityHidden(true)
                Text(ExportChecklistSummary.headline(for: checks))
                    .font(.headline)
                    .foregroundStyle(failed ? Color.red : Color.primary)
                    .accessibilityIdentifier("export.checklist.summary")
            }
            DetailsToggle(title: "The checks", isOpen: $showsList, identifier: "export.checklist.toggle")
            if showsList {
                ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
                    row(for: check)
                }
            }
        }
        .accessibilityElement(children: .contain)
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
        // A note is for information: no warning sign and no color.
        case .note: return "info.circle"
        }
    }

    private func iconColor(for style: ExportChecklistRowStyle) -> Color {
        switch style {
        case .passed: return .green
        case .failed: return .red
        case .note: return .secondary
        }
    }
}
