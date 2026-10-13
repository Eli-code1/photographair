import SwiftUI
import IndoorAirMapperCore

/// Shown under the project list on an iPad without a LiDAR scanner. Design batch E (review D, A3):
/// one quiet line, no box and no warning sign, since there is nothing to do now; which iPads work
/// is one tap away.
struct NoScannerNoticeView: View {
    let notice: DeviceSupportNotice.Notice
    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(notice.quietLine)
                .accessibilityIdentifier("projects.noScanner.line")
            Button(notice.detailsTitle) { showsDetails.toggle() }
                .foregroundStyle(.tint)
                .accessibilityIdentifier("projects.noScanner.detailsButton")
            if showsDetails {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(notice.models, id: \.self) { model in
                        Text(model)
                    }
                }
                .accessibilityIdentifier("projects.noScanner.details")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projects.noScanner")
    }
}
