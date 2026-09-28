import SwiftUI
import IndoorAirMapperCore

/// Task 30: the doors and windows with their states. A row opens the door's or window's
/// inspector. Task 35: shown inside the room panel's "Doors and windows" group, closed at first.
struct ReviewOpeningsRows: View {
    let model: RoomReviewModel

    var body: some View {
        ForEach(model.openings.items) { item in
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
    }
}
