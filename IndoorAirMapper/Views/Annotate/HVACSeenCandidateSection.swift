import IndoorAirMapperCore
import SwiftUI

/// Task 36: a candidate the app saw where a vent is being placed by hand, and its picture.
struct HVACSeenCandidate {
    let candidate: HVACCandidate
    let picture: HVACCandidatePicture?

    var referencePhoto: HVACReferencePhoto? {
        picture.map { HVACReferencePhoto(data: $0.jpegData, fileExtension: "jpg") }
    }
}

/// On the form of a vent placed by hand, in AR and in the 3D review: "The app saw this here. Use
/// its picture and size?" with the picture. Once used, it says so.
struct HVACSeenCandidateSection: View {
    let seen: HVACSeenCandidate
    let isUsed: Bool
    let identifierPrefix: String
    let onUse: () -> Void
    let onDecline: () -> Void

    var body: some View {
        if isUsed {
            Section {
                what.plainLine()
            }
        } else {
            // The words and the picture over the white row; only the two buttons are in it.
            Section {
                HStack {
                    Button(HVACSeenCandidateText.use, action: onUse)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("\(identifierPrefix).seen.use")
                    Button(HVACSeenCandidateText.decline, action: onDecline)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("\(identifierPrefix).seen.decline")
                }
            } header: {
                what
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .textCase(nil)
                    .padding(.bottom, 4)
            }
        }
    }

    private var what: some View {
        HStack(alignment: .top, spacing: 12) {
            if let picture = seen.picture {
                HVACCandidatePictureView(picture: picture, width: 96)
                    .accessibilityElement()
                    .accessibilityLabel("Picture the app took of this spot")
                    .accessibilityIdentifier("\(identifierPrefix).seen.picture")
            }
            Text(isUsed ? HVACSeenCandidateText.used : HVACSeenCandidateText.question)
                .accessibilityIdentifier("\(identifierPrefix).seen.text")
        }
    }
}
