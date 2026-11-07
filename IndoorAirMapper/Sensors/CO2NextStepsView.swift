import IndoorAirMapperCore
import SwiftUI

/// The running reading's "Next steps:" with real bullets: the bullet hangs, and a step that wraps lines
/// up under its own first word. Facts on the screen's background, nothing to tap.
struct CO2NextStepsView: View {
    let steps: CO2NextSteps

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let runningFor = steps.runningFor {
                Text(runningFor)
                    .accessibilityIdentifier("co2.runningFor")
            }
            if let lead = steps.lead {
                Text(lead)
                    .accessibilityIdentifier("co2.coach")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(CO2SessionText.nextStepsHeading)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(Array(steps.steps.enumerated()), id: \.offset) { _, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\u{2022}")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(step)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([CO2SessionText.nextStepsHeading] + steps.steps).joined(separator: " "))
            .accessibilityIdentifier("co2.youCanGo")
            if let note = steps.note {
                Text(note)
                    .detailLine()
                    .accessibilityIdentifier("co2.coach.note")
            }
        }
    }
}
