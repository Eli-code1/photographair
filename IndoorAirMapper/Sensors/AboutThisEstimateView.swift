import IndoorAirMapperCore
import SwiftUI

/// Build 105 (the owner, 2026-11-28: "CAiMIRA background information on the model can be in a separate page"): what
/// the infection estimate means, assumes and leaves out, CERN's own words, and where it comes from, one tap from the
/// number on the CO2 page. Laid out like Acknowledgements and the privacy policy (`ReadingPage`). Every line the old
/// closed group held is here, in the same order (`CO2SessionText.aboutEstimateSections`).
struct AboutThisEstimateView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ReadingPage.spacing) {
                ForEach(CO2SessionText.aboutEstimateSections, id: \.heading) { section in
                    Text(section.heading)
                        .font(.title3.bold())
                        .padding(.top, 12)
                        .accessibilityAddTraits(.isHeader)
                    Text(section.text)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Link(CO2SessionText.aboutCaimiraLink, destination: CO2SessionText.aboutCaimiraURL)
                        .accessibilityIdentifier("estimate.aboutCaimira")
                    Link(CO2SessionText.paperLink, destination: CO2SessionText.paperURL)
                        .accessibilityIdentifier("estimate.paper")
                    NavigationLink {
                        CaimiraLicenseView()
                    } label: {
                        Text(CO2SessionText.caimiraLicenseLink)
                    }
                    .accessibilityIdentifier("estimate.license")
                }
                .padding(.top, 12)
            }
            .readingPageColumn()
            .padding(ReadingPage.padding)
        }
        .readingPageBackground()
        .navigationTitle(CO2SessionText.aboutEstimateTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// CERN's notice and the CAiMIRA license, the same words as in Settings > Acknowledgements.
private struct CaimiraLicenseView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ReadingPage.spacing) {
                Text(AcknowledgementsText.caimiraNotice)
                LicenseParagraphs(fileName: AcknowledgementsText.caimiraLicenseFile)
            }
            .readingPageColumn()
            .padding(ReadingPage.padding)
        }
        .readingPageBackground()
        .navigationTitle(CO2SessionText.caimiraLicenseLink)
        .navigationBarTitleDisplayMode(.inline)
    }
}
