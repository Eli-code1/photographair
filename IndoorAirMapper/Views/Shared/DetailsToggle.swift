import SwiftUI

/// Task 35: the one way the app hides details until asked. A row with the name of what it opens
/// and a chevron; VoiceOver hears the name and whether it is open. Its accessibility value is
/// "open" or "closed", so UI tests open it only when it is closed.
struct DetailsToggle: View {
    let title: String
    @Binding var isOpen: Bool
    let identifier: String

    var body: some View {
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityValue(isOpen ? "open" : "closed")
        .accessibilityHint(isOpen ? "Hides the details" : "Shows the details")
        .accessibilityIdentifier(identifier)
    }
}
