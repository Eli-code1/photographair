import SwiftUI
import IndoorAirMapperCore

/// Shown at the top of the first screen on an iPad without a LiDAR scanner. Two lines, and which
/// iPads work one tap away.
struct NoScannerNoticeView: View {
    let notice: DeviceSupportNotice.Notice
    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(notice.headline, systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .accessibilityIdentifier("projects.noScanner.headline")
            Text(notice.firstLine)
                .font(.subheadline)
                .accessibilityIdentifier("projects.noScanner.firstLine")
            DisclosureGroup(notice.detailsTitle, isExpanded: $showsDetails) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(notice.models, id: \.self) { model in
                        Text(model)
                    }
                    Text(notice.whatStillWorks)
                        .padding(.top, 4)
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("projects.noScanner.details")
            }
            .font(.subheadline)
            .accessibilityIdentifier("projects.noScanner.detailsButton")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.6), lineWidth: 1))
        .padding(.horizontal)
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projects.noScanner")
    }
}
