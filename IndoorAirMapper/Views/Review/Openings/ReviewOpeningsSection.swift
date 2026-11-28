import SwiftUI
import IndoorAirMapperCore

/// Task 30: the doors and windows with their states. A row opens the door's or window's
/// inspector. Task 35: shown inside the room panel's "Doors and windows" group, closed at first.
struct ReviewOpeningsRows: View {
    let model: RoomReviewModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ForEach(model.openings.items) { item in
            Button {
                model.selectOpening(item.id)
            } label: {
                // Task b80 (item 4): black name, grey state and a chevron: the row opens the inspector.
                if typeSize.isAccessibilitySize {
                    // Task 141: at the largest text sizes the state goes under the name, so neither word is cut in two
                    // in the narrow panel ("Clos-ed").
                    OpensRowLabel(title: item.name, detail: OpeningStateText.title(item.resolved.state))
                } else {
                    HStack {
                        Text(item.name)
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 8)
                        Text(OpeningStateText.title(item.resolved.state))
                            .foregroundStyle(Color.secondary)
                        RowChevron()
                    }
                    .contentShape(Rectangle())
                }
            }
            // Task b108: VoiceOver says each one's own state, "Door 1, Open", now that the key under the list is gone.
            .accessibilityLabel(OpeningStateText.accessibilityLabel(name: item.name, state: item.resolved.state))
            .accessibilityIdentifier("review.openingRow.\(item.name)")
            #if DEBUG
            // UI tests read what the scene draws for the door from here, never from pixels.
            .accessibilityValue(model.openingDrawnDescription(item))
            #endif
        }
    }
}
