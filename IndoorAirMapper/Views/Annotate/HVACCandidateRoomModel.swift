import CoreGraphics
import Foundation
import IndoorAirMapperCore
import Observation
import simd

/// "Show in Room" (Task 18): the saved room model with every listed candidate drawn in place, one
/// of them highlighted. Candidates and their decisions come from the review screen's model, so the
/// numbers, the list, and what Confirm and Reject do are the same in both places.
@MainActor
@Observable
final class HVACCandidateRoomModel {
    let review: HVACCandidateReviewModel
    private(set) var highlightedID: UUID?
    private(set) var camera = ReviewCameraFraming.defaultCamera
    private(set) var viewportSize: CGSize = .zero
    /// True until the person moves the camera, so a rotation or resize re-frames only an untouched camera.
    private(set) var isCameraFramed = true
    /// Design batch E (review D, I12): the view opens on the whole room with the vent in it; Center
    /// goes close to the vent. A re-frame keeps what was chosen last.
    private(set) var isFramedOnVent = false

    /// Same field of view as the 3D review, so framing and taps use the same math.
    static let verticalFOVDegrees = RoomReviewModel.verticalFOVDegrees
    static var verticalFOVRadians: Float { verticalFOVDegrees * .pi / 180 }

    init(review: HVACCandidateReviewModel, highlightedID: UUID?) {
        self.review = review
        self.highlightedID = highlightedID
    }

    var highlightedRow: HVACCandidateRow? {
        review.rows.first { $0.id == highlightedID }
    }

    /// Changes whenever what the scene shows changes.
    var sceneKey: String {
        "\(review.revision)-\(highlightedID?.uuidString ?? "none")"
    }

    var viewportAspect: Float {
        guard viewportSize.width > 0, viewportSize.height > 0 else { return 1 }
        return Float(viewportSize.width / viewportSize.height)
    }

    func highlight(_ id: UUID?) {
        highlightedID = review.rows.contains { $0.id == id } ? id : nil
    }

    func updateViewport(_ size: CGSize) {
        guard size != viewportSize, size.width > 0, size.height > 0 else { return }
        viewportSize = size
        if isCameraFramed { isFramedOnVent ? frameHighlighted() : frameRoom() }
    }

    /// The whole room, with every vent drawn in view (the first view of Show in Room).
    func frameRoom() {
        camera = HVACCandidateRoomFraming.roomCamera(
            geometry: review.geometry,
            annotations: review.annotations,
            candidates: review.rows.map(\.candidate),
            viewportAspect: viewportAspect,
            verticalFOVRadians: Self.verticalFOVRadians
        )
        isFramedOnVent = false
        isCameraFramed = true
    }

    /// Looks at the highlighted candidate from the side it faces, or at the whole room without one.
    func frameHighlighted() {
        isFramedOnVent = true
        if let row = highlightedRow {
            camera = HVACCandidateCameraPose.camera(for: row.candidate, room: review.geometry, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians)
        } else if let bounds = ReviewSceneBounds.bounds(geometry: review.geometry, annotations: review.annotations) {
            camera = ReviewCameraFraming.camera(boundsMin: bounds.min, boundsMax: bounds.max, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians, topView: false)
        } else {
            camera = ReviewCameraFraming.defaultCamera
        }
        isCameraFramed = true
    }

    func orbit(deltaAzimuth: Float, deltaElevation: Float) {
        camera.orbit(deltaAzimuth: deltaAzimuth, deltaElevation: deltaElevation)
        isCameraFramed = false
    }

    func pan(deltaRight: Float, deltaUp: Float) {
        camera.pan(deltaRight: deltaRight, deltaUp: deltaUp)
        isCameraFramed = false
    }

    func zoom(scale: Float) {
        camera.zoom(scale: scale)
        isCameraFramed = false
    }

    func project(_ point: SIMD3<Float>) -> SIMD2<Float>? {
        ReviewCameraFraming.project(point, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians)
    }

    func ray(throughNormalized point: SIMD2<Float>) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        ReviewCameraFraming.ray(throughNormalized: point, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians)
    }

    var cameraDescription: String {
        String(
            format: "az=%.1f el=%.1f dist=%.2f",
            locale: Locale(identifier: "en_US_POSIX"),
            camera.azimuthRadians * 180 / .pi, camera.elevationRadians * 180 / .pi, camera.distance
        )
    }

    /// After a decision the candidate is gone from the list, so nothing is highlighted any more.
    func didResolveHighlighted() {
        highlightedID = nil
    }
}
