import IndoorAirMapperCore
import SwiftUI
import UIKit

/// A vent's reference picture: what the camera saw when the vent was found automatically and
/// confirmed (Task 18). Loaded from the room's photos folder; nothing is shown if the file is gone.
struct ReviewHVACReferencePicture: View {
    let model: RoomReviewModel
    let hvac: HVACAnnotation
    @State private var image: UIImage?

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
            } else {
                Text("The picture could not be loaded.")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: hvac.id) {
            guard let url = await model.referencePhotoURL(for: hvac), let data = try? Data(contentsOf: url) else {
                image = nil
                return
            }
            image = UIImage(data: data)
        }
    }
}
