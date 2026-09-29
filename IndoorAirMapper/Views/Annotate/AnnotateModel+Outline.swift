import CoreGraphics
import Foundation
import IndoorAirMapperCore
import simd

/// Finds the outline of the vent around a tap (task 37). The app looks with Vision over the
/// frames of the next seconds (`VisionVentOutlineFinder`); the form harness uses a fake.
@MainActor
protocol VentOutlineFinding: AnyObject {
    /// Nil when no outline that looks like a vent is found before `deadline`.
    func findOutline(around tap: RaycastHit, deadline: Date) async -> VentOutlineFinding.Result?
}

extension VentOutlineFinding {
    typealias Result = VentOutlineFindingResult
}

struct VentOutlineFindingResult {
    let outline: VentOutline
    /// How many camera frames were looked at, for the device self test.
    let framesSearched: Int
}

/// One-tap size: after the vent's center is placed, its outline is looked for, shown on the
/// camera picture, and taken with "Looks right". Nothing is stored here: the vent is saved from
/// the form, with the frame check right before the write (task 12).
extension AnnotateModel {
    /// Task 36's lookup of what the app saw here comes first. When it found a candidate whose
    /// outline looks like a vent around the tap, that outline is shown; otherwise Vision looks for
    /// the edges in the next frames. Without a surface direction there is no plane for an
    /// outline, and the form opens at once (task 36's offer still arrives there).
    func beginOutlineSearch(at hit: RaycastHit) {
        let position = pendingHVAC?.placement.transform.position ?? hit.position
        guard hit.normal != nil else {
            openVentForm(outlineNotFound: false)
            Task { await self.lookUpSeenCandidate(at: position) }
            return
        }
        mode = .findingOutline
        outlineSearch?.cancel()
        outlineSearch = Task { [weak self] in
            guard let self else { return }
            await lookUpSeenCandidate(at: position)
            guard !Task.isCancelled, mode == .findingOutline else { return }
            let camera = viewCamera?.position ?? hit.position + (hit.normal ?? SIMD3(0, 0, 1))
            if let seen = pendingHVAC?.seen,
               case .success(let outline) = VentOutlineMeasurement.measure(corners: VentOutlineMeasurement.corners(of: seen.candidate), tap: hit.position, cameraPosition: camera) {
                showOutline(outline, tap: hit.position, isSeen: true)
                return
            }
            let result = await outlineFinder.findOutline(around: hit, deadline: Date().addingTimeInterval(VentOutlineConstants.searchSeconds))
            guard !Task.isCancelled, mode == .findingOutline else { return }
            lastOutlineSearchFrames = result?.framesSearched ?? (outlineFinder as? VisionVentOutlineFinder)?.lastFrames
            if let result {
                showOutline(result.outline, tap: hit.position, isSeen: false)
            } else {
                openVentForm(outlineNotFound: true)
            }
        }
    }

    private func showOutline(_ outline: VentOutline, tap: SIMD3<Float>, isSeen: Bool) {
        reviewedOutline = outline
        reviewedOutlineIsSeen = isSeen
        outlineTap = tap
        mode = .reviewingOutline
    }

    /// "Looks right": the outline's size and edges go into the vent form, measured by the app.
    /// The unchanged outline of a seen candidate takes task 36's way: its size, turn and picture.
    func acceptOutline() {
        guard let outline = reviewedOutline else { return }
        if reviewedOutlineIsSeen, pendingHVAC?.seen != nil {
            pendingHVAC?.useSeen()
        } else {
            pendingHVAC?.setOutline(outline)
        }
        reviewedOutline = nil
        reviewedOutlineIsSeen = false
        openVentForm(outlineNotFound: false)
    }

    /// "Set size myself": the form opens with the common sizes and the sliders.
    func declineOutline() {
        reviewedOutline = nil
        reviewedOutlineIsSeen = false
        pendingHVAC?.setOutline(nil)
        openVentForm(outlineNotFound: false)
    }

    /// A corner handle was dragged to a point of the camera view. The corner moves on the outline's
    /// plane; an outline that stops looking like a vent (too small, tap outside) is not taken.
    func moveOutlineCorner(_ index: Int, to screenPoint: CGPoint) {
        guard let outline = reviewedOutline, let camera = viewCamera, let tap = outlineTap else { return }
        let point = SIMD2<Float>(Float(screenPoint.x), Float(screenPoint.y))
        if case .success(let moved) = VentOutlineMeasurement.moving(outline, corner: index, toScreenPoint: point, camera: camera, tap: tap) {
            reviewedOutline = moved
            reviewedOutlineIsSeen = false
        }
    }

    /// The outline's corners on screen, nil while it is not in the picture.
    var outlineScreenCorners: [CGPoint]? {
        guard let outline = reviewedOutline, let camera = viewCamera else { return nil }
        let points = outline.corners.compactMap(camera.project)
        guard points.count == 4 else { return nil }
        return points.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
    }

    var outlineSizeText: String? {
        reviewedOutline.map { VentOutlineTexts.size(widthMeters: $0.widthMeters, heightMeters: $0.heightMeters) }
    }

    func cancelOutline() {
        outlineSearch?.cancel()
        outlineSearch = nil
        reviewedOutline = nil
        reviewedOutlineIsSeen = false
    }

    private func openVentForm(outlineNotFound: Bool) {
        outlineSearch = nil
        pendingHVAC?.outlineNotFound = outlineNotFound
        mode = .idle
        sheet = .hvacForm
    }
}
