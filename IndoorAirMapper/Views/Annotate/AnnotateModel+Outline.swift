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
    /// A candidate the app saw within 0.5 m of the tap is offered first. MERGE (task 36): replace
    /// the body with task 36's function that finds the candidate near a vent placed by hand.
    func candidateNear(_ position: SIMD3<Float>) -> HVACCandidate? {
        let candidates = environment.hvacPipeline.candidates(for: roomID) ?? []
        return candidates
            .filter { simd_distance($0.center.simd, position) <= 0.5 }
            .min { simd_distance($0.center.simd, position) < simd_distance($1.center.simd, position) }
    }

    func beginOutlineSearch(at hit: RaycastHit) {
        guard hit.normal != nil else {
            // No surface direction: no plane to put an outline on. The sizes are set by hand.
            openVentForm(outlineNotFound: false)
            return
        }
        let camera = viewCamera?.position ?? hit.position + (hit.normal ?? SIMD3(0, 0, 1))
        if let candidate = candidateNear(hit.position),
           case .success(let outline) = VentOutlineMeasurement.measure(corners: VentOutlineMeasurement.corners(of: candidate), tap: hit.position, cameraPosition: camera) {
            showOutline(outline, tap: hit.position)
            return
        }
        mode = .findingOutline
        outlineSearch?.cancel()
        outlineSearch = Task { [weak self] in
            guard let self else { return }
            let result = await outlineFinder.findOutline(around: hit, deadline: Date().addingTimeInterval(VentOutlineConstants.searchSeconds))
            guard !Task.isCancelled, mode == .findingOutline else { return }
            lastOutlineSearchFrames = result?.framesSearched ?? (outlineFinder as? VisionVentOutlineFinder)?.lastFrames
            if let result {
                showOutline(result.outline, tap: hit.position)
            } else {
                openVentForm(outlineNotFound: true)
            }
        }
    }

    private func showOutline(_ outline: VentOutline, tap: SIMD3<Float>) {
        reviewedOutline = outline
        outlineTap = tap
        mode = .reviewingOutline
    }

    /// "Looks right": the outline's size and edges go into the vent form, measured by the app.
    func acceptOutline() {
        guard let outline = reviewedOutline else { return }
        pendingHVAC?.setOutline(outline)
        reviewedOutline = nil
        openVentForm(outlineNotFound: false)
    }

    /// "Set size myself": the form opens with the common sizes and the sliders.
    func declineOutline() {
        reviewedOutline = nil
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
    }

    private func openVentForm(outlineNotFound: Bool) {
        outlineSearch = nil
        pendingHVAC?.outlineNotFound = outlineNotFound
        mode = .idle
        sheet = .hvacForm
    }
}
