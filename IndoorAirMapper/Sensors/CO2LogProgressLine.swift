import IndoorAirMapperCore
import SwiftUI

/// Task b85: the status line for reading the sensor's log, with a bar under it once the sensor has
/// said how much it holds. A status, never a white row and never a button: `.plainLine()` where it goes.
struct CO2LogProgressLine: View {
    let progress: CO2LogProgress
    var identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StatusLine(mark: .working, headline: progress.line)
            if progress.isKnown {
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.line)
        .accessibilityIdentifier(identifier)
    }
}
