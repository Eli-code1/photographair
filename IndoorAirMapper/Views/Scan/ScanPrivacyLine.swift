import IndoorAirMapperCore
import SwiftUI

/// The privacy note over the camera picture: a quiet line along the bottom, no box and no button.
/// The soft shade under it keeps white words readable on a bright wall, and fades out above them,
/// so the middle of the picture, where RoomPlan shows its coaching, stays clear. It takes no
/// touches, so a vent outline or anything else under it can still be tapped.
struct ScanPrivacyLine: View {
    var body: some View {
        Text(ScanPrivacyNote.text)
            .font(.footnote.weight(.medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.8), radius: 2)
            .frame(maxWidth: 560)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                    .padding(.horizontal, -40)
                    .padding(.bottom, -40)
            }
            .allowsHitTesting(false)
            .accessibilityIdentifier("scan.privacyNote")
    }
}
