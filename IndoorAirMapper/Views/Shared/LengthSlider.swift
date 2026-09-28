import SwiftUI
import IndoorAirMapperCore

/// One length set with a slider in whole centimeters, the value shown next to it, and minus and
/// plus buttons for single steps. The scale, the range, and the text are `LengthSliderScale`.
struct LengthSlider: View {
    let title: String
    @Binding var centimeters: Int
    let identifier: String

    private var sliderValue: Binding<Double> {
        Binding(
            get: { Double(LengthSliderScale.clamped(centimeters)) },
            set: { centimeters = LengthSliderScale.clamped(Int($0.rounded())) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(LengthSliderScale.displayText(centimeters: centimeters))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("\(identifier).value")
            }
            HStack(spacing: 12) {
                stepButton(by: -1, systemImage: "minus", label: "\(title) 1 centimeter smaller", suffix: "minus")
                Slider(
                    value: sliderValue,
                    in: Double(LengthSliderScale.minimumCentimeters)...Double(LengthSliderScale.maximumCentimeters),
                    step: Double(LengthSliderScale.stepCentimeters)
                )
                .accessibilityLabel(title)
                .accessibilityValue(LengthSliderScale.spokenText(centimeters: centimeters))
                // VoiceOver's own slider steps are a tenth of the range; a vent is sized in single centimeters.
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: centimeters = LengthSliderScale.stepped(centimeters, by: 1)
                    case .decrement: centimeters = LengthSliderScale.stepped(centimeters, by: -1)
                    @unknown default: break
                    }
                }
                .accessibilityIdentifier("\(identifier).slider")
                stepButton(by: 1, systemImage: "plus", label: "\(title) 1 centimeter larger", suffix: "plus")
            }
        }
        .padding(.vertical, 2)
    }

    private func stepButton(by steps: Int, systemImage: String, label: String, suffix: String) -> some View {
        Button {
            centimeters = LengthSliderScale.stepped(centimeters, by: steps)
        } label: {
            Image(systemName: systemImage)
                .frame(width: 28, height: 28)
        }
        // Borderless, so a tap on one button in a Form row does not also trigger the other.
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityIdentifier("\(identifier).\(suffix)")
    }
}
