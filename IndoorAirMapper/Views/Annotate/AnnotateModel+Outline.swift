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
    /// Task 47: an outline to pull into shape is offered when none is found. The form harness
    /// turns it off for the tests that go straight to the form.
    var offersOutlineWhenNotFound: Bool { get }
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
/// camera picture, and taken with "Looks Right". When none is found, one is offered to pull into
/// shape (task 47). Nothing is stored here: the vent is saved from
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
        AppLog.step("outline search")
        outlineSearch?.cancel()
        outlineSearch = Task { [weak self] in
            guard let self else { return }
            await lookUpSeenCandidate(at: position)
            guard !Task.isCancelled, mode == .findingOutline else { return }
            let camera = viewCameraInTheScan?.position ?? hit.position + (hit.normal ?? SIMD3(0, 0, 1))
            if let seen = pendingHVAC?.seen,
               case .success(let outline) = VentOutlineMeasurement.measure(corners: VentOutlineMeasurement.corners(of: seen.candidate), tap: hit.position, cameraPosition: camera) {
                showOutline(outline, tap: hit.position, origin: .seen)
                return
            }
            let result = await outlineFinder.findOutline(around: hit, deadline: Date().addingTimeInterval(VentOutlineConstants.searchSeconds))
            guard !Task.isCancelled, mode == .findingOutline else { return }
            lastOutlineSearchFrames = result?.framesSearched ?? (outlineFinder as? VisionVentOutlineFinder)?.lastFrames
            if let result {
                showOutline(result.outline, tap: hit.position, origin: .found)
            } else if frameVerifiedNow, let offered = await offeredOutline(at: hit), !Task.isCancelled, mode == .findingOutline {
                // Only while the frame is verified: an outline offered in a frame that is not
                // would be drawn in the wrong place and look right (review A, M4).
                showOutline(offered, tap: hit.position, origin: .offered)
            } else if !Task.isCancelled, mode == .findingOutline {
                openVentForm(outlineNotFound: true)
            }
        }
    }

    /// Task 47: nothing was found, so an outline is offered on the tapped surface, turned along
    /// the nearest wall of the room model, of the size of the vent the app saw there or of a
    /// common size. Nil when the finder offers none or no outline can be built.
    private func offeredOutline(at hit: RaycastHit) async -> VentOutline? {
        guard outlineFinder.offersOutlineWhenNotFound, let normal = hit.normal else { return nil }
        // Task 133: the tap is in the scan's frame, so the walls it is turned along are too.
        let geometry = try? await environment.projectStore.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
        let camera = viewCameraInTheScan?.position ?? hit.position + normal
        return VentOutlineOffer.outline(
            tap: hit.position, normal: normal, cameraPosition: camera, walls: geometry?.surfaces ?? [], seen: pendingHVAC?.seen?.candidate
        )
    }

    private func showOutline(_ outline: VentOutline, tap: SIMD3<Float>, origin: VentOutlineOrigin) {
        reviewedOutline = outline
        reviewedOutlineOrigin = origin
        outlineTap = tap
        mode = .reviewingOutline
    }

    /// "Looks Right": the outline's size and edges go into the vent form, measured by the app
    /// for a found outline, set by the user for one the app offered (task 47) or one whose
    /// corners were dragged.
    /// The unchanged outline of a seen candidate takes task 36's way: its size, turn and picture.
    func acceptOutline() {
        guard let outline = reviewedOutline else { return }
        if reviewedOutlineOrigin == .seen, pendingHVAC?.seen != nil {
            pendingHVAC?.useSeen()
        } else {
            pendingHVAC?.setOutline(outline, origin: reviewedOutlineOrigin)
        }
        reviewedOutline = nil
        reviewedOutlineOrigin = .found
        openVentForm(outlineNotFound: false)
    }

    /// "Set Size Myself": the form opens with the common sizes and the sliders. After an offered
    /// outline it still says that the edges were not found.
    func declineOutline() {
        let wasOffered = reviewedOutlineOrigin == .offered
        reviewedOutline = nil
        reviewedOutlineOrigin = .found
        pendingHVAC?.setOutline(nil)
        // Design D: the person asked to set the size, so the sliders are open.
        pendingHVAC?.size.open()
        openVentForm(outlineNotFound: wasOffered)
    }

    /// A corner handle was dragged to a point of the camera view. The corner moves on the outline's
    /// plane; an outline that stops looking like a vent (too small, tap outside) is not taken.
    func moveOutlineCorner(_ index: Int, to screenPoint: CGPoint) {
        guard let outline = reviewedOutline, let camera = viewCameraInTheScan, let tap = outlineTap else { return }
        let point = SIMD2<Float>(Float(screenPoint.x), Float(screenPoint.y))
        if case .success(let moved) = VentOutlineMeasurement.moving(outline, corner: index, toScreenPoint: point, camera: camera, tap: tap) {
            reviewedOutline = moved
            // A size pulled into shape by hand is the user's, not measured by the app (review A, I3).
            reviewedOutlineOrigin = reviewedOutlineOrigin.afterCornerMoved
        }
    }

    /// The view's camera in the scan's numbers. The outline under review is in them (its corners come from placing
    /// raycasts, the tap too), so it is drawn and dragged with this camera; the plain `viewCamera` would put it off by
    /// the true floor shift of a come back (review of task 95, must-fix 2). The vent search's highlights stay on the
    /// plain camera until its candidates are in the scan's numbers too.
    var viewCameraInTheScan: ViewCamera? {
        viewCamera.map { TrueFloorShift.inTheScan($0, shiftMeters: sessionManager.trueFloorShiftMeters) }
    }

    /// The outline's corners on screen, nil while it is not in the picture.
    var outlineScreenCorners: [CGPoint]? {
        guard let outline = reviewedOutline, let camera = viewCameraInTheScan else { return nil }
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
        reviewedOutlineOrigin = .found
    }

    private func openVentForm(outlineNotFound: Bool) {
        outlineSearch = nil
        pendingHVAC?.outlineNotFound = outlineNotFound
        mode = .idle
        sheet = .hvacForm
    }
}
