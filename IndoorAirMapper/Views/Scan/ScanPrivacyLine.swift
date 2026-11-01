import IndoorAirMapperCore
import SwiftUI

/// The privacy note over the camera picture: a quiet line along the bottom, set like a subtitle.
/// White words on an even dark backing read over any picture, bright or dark, and the plain square
/// shape hugging the words doesn't look like a button. There is nothing to dismiss. It takes no
/// touches, so a vent outline or anything else under it can still be tapped.
struct ScanPrivacyLine: View {
    var body: some View {
        Text(ScanPrivacyNote.text)
            .font(.footnote.weight(.medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.75))
            .frame(maxWidth: 580)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            .accessibilityIdentifier("scan.privacyNote")
    }
}
