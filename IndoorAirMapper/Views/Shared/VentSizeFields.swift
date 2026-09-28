import SwiftUI
import IndoorAirMapperCore

/// The size rows of a vent form: a "Size not known" switch, width and height sliders, the common
/// sizes as one-tap buttons, and the note and button for a size the app measured.
struct VentSizeFields: View {
    @Binding var size: VentSizeForm
    let identifierPrefix: String

    private var sizeNotKnown: Binding<Bool> {
        Binding(get: { !size.isKnown }, set: { size.isKnown = !$0 })
    }

    private func centimeters(_ side: VentSizeSide) -> Binding<Int> {
        Binding(get: { size.centimeters(side) }, set: { size.set(side, centimeters: $0) })
    }

    var body: some View {
        Toggle("Size not known", isOn: sizeNotKnown)
            .accessibilityIdentifier("\(identifierPrefix).sizeNotKnown")
        if size.isKnown {
            LengthSlider(title: "Width", centimeters: centimeters(.width), identifier: "\(identifierPrefix).width")
            LengthSlider(title: "Height", centimeters: centimeters(.height), identifier: "\(identifierPrefix).height")
            commonSizes
        }
        if size.showsMeasuredNote {
            Label("Measured by the app", systemImage: "ruler")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("\(identifierPrefix).sizeMeasured")
        }
        if size.canReturnToMeasured {
            Button("Back to measured") { size.returnToMeasured() }
                .accessibilityIdentifier("\(identifierPrefix).backToMeasured")
        }
    }

    private var commonSizes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Common sizes (cm)")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(VentCommonSizes.all) { common in
                        Button(common.title) { size.choose(common) }
                            .buttonStyle(.bordered)
                            .accessibilityLabel(common.spokenTitle)
                            .accessibilityIdentifier("\(identifierPrefix).commonSize.\(common.id)")
                    }
                }
            }
        }
    }
}
