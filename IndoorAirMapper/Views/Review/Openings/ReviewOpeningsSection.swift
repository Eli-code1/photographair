import SwiftUI
import IndoorAirMapperCore

/// Task 30: the room panel's list of doors and windows with their states, and the legend of how
/// the drawing shows them. A row opens the door's or window's inspector.
struct ReviewOpeningsSection: View {
    let model: RoomReviewModel

    var body: some View {
        let items = model.openings.items
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    Button {
                        model.selectOpening(item.id)
                    } label: {
                        LabeledContent(item.name, value: OpeningStateText.title(item.resolved.state))
                    }
                    .accessibilityIdentifier("review.openingRow.\(item.name)")
                    #if DEBUG
                    // UI tests read what the scene draws for the door from here, never from pixels.
                    .accessibilityValue(model.openingDrawnDescription(item))
                    #endif
                }
            } header: {
                Text("Doors and windows")
            } footer: {
                Text(OpeningStateText.legend)
                    .accessibilityIdentifier("review.openingLegend")
            }
        }
    }
}
