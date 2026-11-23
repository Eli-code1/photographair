import IndoorAirMapperCore
import SwiftUI
import UIKit

/// A candidate's thumbnail ready to show: the decoded image, the detected rectangle in it, and how
/// to turn it upright. Built from the pipeline's thumbnail sources by the review model.
struct HVACCandidatePicture: Identifiable {
    let candidateID: UUID
    let number: Int
    let image: UIImage
    /// The stored JPEG, kept so a confirmed candidate can hand it to its vent unchanged.
    let jpegData: Data
    /// Top left, top right, bottom right, bottom left, normalized in the stored image.
    let corners: [CGPoint]
    let rotationDegrees: Double
    var id: UUID { candidateID }

    init?(candidateID: UUID, number: Int, data: Data, info: HVACCandidateThumbnailInfo) {
        guard info.corners.count == 4 else { return nil }
        self.init(candidateID: candidateID, number: number, data: data, orientation: info.orientation, corners: info.corners)
    }

    init?(candidateID: UUID, number: Int, data: Data, orientation: HVACThumbnailOrientation, corners: [HVACThumbnailPoint] = []) {
        guard let image = UIImage(data: data) else { return nil }
        self.candidateID = candidateID
        self.number = number
        self.image = image
        jpegData = data
        self.corners = corners.map { CGPoint(x: $0.x, y: $0.y) }
        rotationDegrees = orientation.displayRotationDegrees
    }

    var isQuarterTurn: Bool { abs(rotationDegrees).truncatingRemainder(dividingBy: 180) == 90 }

    /// Width over height as shown, after the rotation.
    var displayAspect: CGFloat {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return 1 }
        return isQuarterTurn ? size.height / size.width : size.width / size.height
    }
}

/// The picture upright, with the detected rectangle outlined on it.
struct HVACCandidatePictureView: View {
    let picture: HVACCandidatePicture
    let width: CGFloat

    var body: some View {
        let outer = CGSize(width: width, height: width / picture.displayAspect)
        let inner = picture.isQuarterTurn ? CGSize(width: outer.height, height: outer.width) : outer
        ZStack {
            Image(uiImage: picture.image)
                .resizable()
                .frame(width: inner.width, height: inner.height)
            outline(in: inner)
                .stroke(Color.yellow, lineWidth: max(2, width / 120))
                .frame(width: inner.width, height: inner.height)
        }
        .rotationEffect(.degrees(picture.rotationDegrees))
        .frame(width: outer.width, height: outer.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityElement()
        .accessibilityLabel(AppWords.pictureLabel(picture.number))
    }

    private func outline(in size: CGSize) -> Path {
        Path { path in
            let points = picture.corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            guard let first = points.first else { return }
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
            path.closeSubpath()
        }
    }
}

/// Stand-in for a candidate from older data, which has no picture.
struct HVACCandidatePicturePlaceholder: View {
    let width: CGFloat

    var body: some View {
        // Design A (review D, I9): a grey picture symbol only; the words are for VoiceOver.
        Image(systemName: "photo")
            .font(.title2)
            .foregroundStyle(.secondary)
        .frame(width: width, height: width * 0.75)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement()
        .accessibilityLabel(HVACCandidateText.noPicture)
        .accessibilityIdentifier("hvacReview.noPicture")
    }
}

/// The picture large, opened by tapping a row's thumbnail. Reads only the picture it was given.
struct HVACCandidatePictureSheet: View {
    let picture: HVACCandidatePicture
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let width = min(geometry.size.width - 32, (geometry.size.height - 32) * picture.displayAspect)
                HVACCandidatePictureView(picture: picture, width: max(width, 100))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("hvacPicture.large")
            }
            .navigationTitle(HVACCandidateText.candidateTitle(picture.number))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("hvacPicture.doneButton")
                }
            }
        }
    }
}
