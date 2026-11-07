import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Task 89: the "CO2" row of the room screen (it was "CO2 sensor" with "Fetch history" in task
/// 82). It opens the room's CO2 page; under it the one calm line when Bluetooth is off or refused.
struct CO2RoomSection: View {
    let model: RoomSensorModel
    let open: () -> Void

    var body: some View {
        Section {
            Button(action: open) {
                LabeledContent {
                    HStack(spacing: 6) {
                        Text(model.rowValue)
                            .multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                } label: {
                    // Task b86 (the owner, 2026-11-06): a small Beta tag beside the CO2 row.
                    HStack(spacing: 6) {
                        Text(CO2SessionText.rowTitle)
                        BetaTag()
                    }
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("room.co2")
        } footer: {
            // Under the row, on the screen's background.
            CO2SensorAccessLine(access: model.access)
        }
    }
}

/// The calm line with the system Settings link, nothing when the radio is ready.
struct CO2SensorAccessLine: View {
    let access: CO2SensorAccess

    var body: some View {
        if let line = access.line {
            VStack(alignment: .leading, spacing: 4) {
                // The system grey of a footer (build 79); on the background elsewhere it's the body color.
                Text(line)
                    .accessibilityIdentifier("room.co2AccessLine")
                if access.offersSettings {
                    Button(CO2SensorText.openSettings) {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                }
            }
        }
    }
}

/// Task b86 (the owner, 2026-11-06: "maybe in a future build add a beta label next to the CO2 stuff"): the small
/// "Beta" tag in the system's capsule style, like Apple's own beta tags: the secondary color, a caption font, a
/// rounded fill. Information, not a button.
struct BetaTag: View {
    var body: some View {
        Text(CO2SessionText.betaTag)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
            // Its whole word always: the title bar squeezed it to "B..." (task b86's first picture).
            .fixedSize()
    }
}
