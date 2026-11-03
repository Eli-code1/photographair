import SwiftUI
import IndoorAirMapperCore

/// Shown under the project list on an iPad without a LiDAR scanner. Design batch E (review D, A3):
/// one quiet line, no box and no warning sign, since there is nothing to do now; which iPads work
/// is one tap away.
struct NoScannerNoticeView: View {
    let notice: DeviceSupportNotice.Notice
    /// Task b80 (item 10): leading under the list, centered in the empty state.
    var alignment: HorizontalAlignment = .leading
    @State private var showsDetails = false

    private var textAlignment: TextAlignment { alignment == .center ? .center : .leading }
    private var frameAlignment: Alignment { alignment == .center ? .center : .leading }

    var body: some View {
        VStack(alignment: alignment, spacing: 6) {
            Text(notice.quietLine)
                .accessibilityIdentifier("projects.noScanner.line")
            Button(notice.detailsTitle) { showsDetails.toggle() }
                .foregroundStyle(.tint)
                .accessibilityIdentifier("projects.noScanner.detailsButton")
            if showsDetails {
                VStack(alignment: alignment, spacing: 4) {
                    ForEach(notice.models, id: \.self) { model in
                        Text(model)
                    }
                }
                .accessibilityIdentifier("projects.noScanner.details")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(textAlignment)
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projects.noScanner")
    }
}
