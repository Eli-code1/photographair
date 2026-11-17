import IndoorAirMapperCore
import SwiftUI
import UIKit

/// A vent's reference picture: what the camera saw when the vent was found automatically and
/// confirmed (Task 18). Loaded from the room's photos folder; nothing is shown if the file is gone.
struct ReviewHVACReferencePicture: View {
    let model: RoomReviewModel
    let hvac: HVACAnnotation
    @State private var image: UIImage?
    /// Task b106: the line that the picture couldn't be loaded waits until loading has ended, so it never
    /// shows for a moment while the picture is still on its way.
    @State private var hasLoaded = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Reference picture of this vent")
                    .accessibilityIdentifier("review.inspector.referencePicture")
            } else if hasLoaded {
                // Says something, does nothing: on the background, not in a white row.
                Text(ReviewScreenText.pictureNotLoaded)
                    .foregroundStyle(.secondary)
                    .plainLine()
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .plainLine()
            }
        }
        .task(id: hvac.id) {
            hasLoaded = false
            image = nil
            defer { hasLoaded = true }
            guard let url = await model.referencePhotoURL(for: hvac), let data = try? Data(contentsOf: url) else {
                image = nil
                return
            }
            image = UIImage(data: data)
        }
    }
}
