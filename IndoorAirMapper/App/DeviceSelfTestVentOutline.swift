#if DEBUG
// Debug builds only. The `ventOutline` mode of the device self test (task 37): it needs a person
// who points the iPad at a vent. After a short scan the annotation screen opens, a supply vent is
// placed at the middle of the picture through the real Place code, and the one-tap search runs.
// It prints what was found: the size, how long it took, and how many frames were looked at.
//
//   xcrun devicectl device process launch --console --device <id> -- <bundle id> -deviceSelfTest ventOutline

import Foundation
import IndoorAirMapperCore
import UIKit

extension DeviceSelfTest {
    /// Five tries, one every few seconds, so the person can aim at a vent between them.
    static let ventOutlineTries = 5

    func runVentOutline() async throws {
        let project = try await makeProject()
        // The scan overlay (task 37 point 5): the same projection the layer over RoomPlan's view
        // uses, sampled once a second while the capture runs.
        let highlights = ScanVentHighlights(
            sessionManager: environment.arSessionManager, pipeline: environment.hvacPipeline, store: environment.projectStore, projectID: project.id,
            roomID: { [weak self] in self?.target?.roomID ?? UUID() },
            // Task 130, review 2: the scan's real end for the outline line.
            captureEnd: { [weak self] in self?.target?.model.phase.outlineCaptureEnd ?? .cancelled }
        )
        highlights.viewportSize = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.coordinateSpace.bounds.size }.first ?? .zero
        highlights.start()
        let sampler = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                let shown = highlights.highlights
                self?.emit("scanOverlay highlights=\(shown.count) centers=\(shown.map { "\(Int($0.center.x)),\(Int($0.center.y))" }.joined(separator: " "))")
            }
        }
        let scan = try await scanRoom(named: "Self Test Vent Outline", in: project, captureSeconds: Self.captureSeconds)
        sampler.cancel()
        highlights.stop()
        await reportResult(of: scan)
        guard case .complete(let completion) = scan.model.phase else {
            throw SelfTestFailure("scan did not complete, phase=\(SelfTestText.describe(scan.model.phase))")
        }
        if completion.placementBlockMessage != nil {
            _ = await scan.model.recordChoiceToContinue()
        }
        let model = AnnotateModel(projectID: project.id, roomID: scan.model.roomID, environment: environment)
        annotation = model
        let ready = await wait(upTo: 20) { !model.isPreparing && model.isPlacementAllowedNow }
        emit("ventOutline annotationReady=\(ready)")
        guard ready else { throw SelfTestFailure("placing never became allowed") }

        for attempt in 1...Self.ventOutlineTries {
            emit("ventOutline try=\(attempt) aim the middle of the picture at a vent")
            try await Task.sleep(for: .seconds(3))
            model.chooseHVACType(.supply)
            let started = Date()
            model.place()
            _ = await wait(upTo: VentOutlineConstants.searchSeconds + 2) { model.mode != .findingOutline }
            let seconds = Date().timeIntervalSince(started)
            if model.mode == .reviewingOutline, model.reviewedOutlineOrigin == .offered, let outline = model.reviewedOutline {
                // Task 47: nothing found, an outline of the common size (or of the vent seen there) is offered.
                emit(String(format: "ventOutline offered width=%.3f height=%.3f seconds=%.2f frames=%d completedCorners=%d onScreen=%@",
                            outline.widthMeters, outline.heightMeters, seconds, model.lastOutlineSearchFrames ?? 0, completedCorners(of: model),
                            model.outlineScreenCorners == nil ? "no" : "yes"))
                model.cancelMode()
            } else if model.mode == .reviewingOutline, let outline = model.reviewedOutline {
                emit(String(format: "ventOutline found origin=%@ width=%.3f height=%.3f seconds=%.2f frames=%d completedCorners=%d onScreen=%@",
                            model.reviewedOutlineOrigin == .seen ? "seen" : "search",
                            outline.widthMeters, outline.heightMeters, seconds, model.lastOutlineSearchFrames ?? 0, completedCorners(of: model),
                            model.outlineScreenCorners == nil ? "no" : "yes"))
                model.cancelMode()
            } else {
                emit(String(format: "ventOutline notFound seconds=%.2f frames=%d completedCorners=%d formOpen=%@ message=\"%@\"",
                            seconds, model.lastOutlineSearchFrames ?? 0, completedCorners(of: model), model.sheet == .hvacForm ? "yes" : "no",
                            model.message.map(SelfTestText.oneLine) ?? "none"))
                model.discardPending()
            }
            try await Task.sleep(for: .seconds(1))
        }
        model.close()
        annotation = nil
    }

    /// Task 47: rectangles of the last search whose one missing corner was put on the plane of the other three.
    private func completedCorners(of model: AnnotateModel) -> Int {
        (model.outlineFinder as? VisionVentOutlineFinder)?.completedCorners ?? 0
    }
}
#endif
