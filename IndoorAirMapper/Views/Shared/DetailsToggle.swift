import SwiftUI

/// Task 35: the one way the app hides details until asked. A row with the name of what it opens
/// and a chevron; VoiceOver hears the name and whether it is open. Its accessibility value is
/// "open" or "closed", so UI tests open it only when it is closed.
struct DetailsToggle: View {
    /// Where the toggle sits. `.inline` is the toggle on its own line, as on every screen;
    /// `.cardRow` is a row of a light card (task b113: the others under Possible Vents on the
    /// scan-finished screen): the label in the text color, the inset of the card's other rows, and
    /// the whole row to tap.
    enum Look {
        case inline
        case cardRow
    }

    let title: String
    @Binding var isOpen: Bool
    let identifier: String
    var look: Look = .inline

    var body: some View {
        switch look {
        case .inline:
            button
        case .cardRow:
            // A row of the card reads as the card's other rows: the label in the text color.
            button.tint(.primary)
        }
    }

    private var button: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isOpen.toggle() }
        } label: {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(look == .cardRow ? Self.cardRowInsets : EdgeInsets())
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityValue(isOpen ? "open" : "closed")
        .accessibilityHint(isOpen ? "Hides the details" : "Shows the details")
        .accessibilityIdentifier(identifier)
    }

    /// The inset of a row on a light card: 16 points at the sides, 12 above and below.
    static let cardRowInsets = EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
}
