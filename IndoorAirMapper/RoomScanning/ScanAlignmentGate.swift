import CoreGraphics
import Foundation
import IndoorAirMapperCore

/// Decides, records, and enforces whether annotations may be placed in a scanned room
/// (`ScanRules.placementBlockMessage`). Used by the scan flow, and by every screen that lets
/// the user place something in a room that was scanned earlier in this session.
@MainActor
struct ScanAlignmentGate {
    /// Points per side of the grid across the camera image after a scan.
    static let fullGridSide = 7
    /// A smaller grid is used while RoomPlan is capturing, every two seconds.
    static let captureGridSide = 4

    let store: any ProjectStoring
    let sessionManager: ARSessionManager
    let sampler: any ScanSampling

    /// Samples taken after the configuration switch, by how they were found.
    struct PostSwitchSamples {
        /// From depth data, on whatever surface is there.
        var estimated: [ScanAlignmentSample]
        /// On vertical planes that plane detection has outlined.
        var onVerticalPlanes: [ScanAlignmentSample]

        var all: [ScanAlignmentSample] {
            estimated + onVerticalPlanes
        }
    }

    /// Samples from a grid of points across the camera image. The outer part of the image is
    /// left out, because raycasts miss most often there. The samples come from ARKit (LiDAR
    /// depth, planes, mesh), never from RoomPlan, so both sides of the comparison are independent.
    func samples(gridSide: Int) -> [ScanAlignmentSample] {
        gridPoints(side: gridSide).compactMap { sampler.alignmentSample(normalizedImagePoint: $0) }
    }

    /// After the switch vertical plane detection is on, so walls can also be hit as planes,
    /// with the normal of the plane. Both kinds of samples go into the check.
    func samplesAfterSwitch() -> PostSwitchSamples {
        let points = gridPoints(side: Self.fullGridSide)
        return PostSwitchSamples(
            estimated: points.compactMap { sampler.alignmentSample(normalizedImagePoint: $0) },
            onVerticalPlanes: points.compactMap { sampler.verticalPlaneSample(normalizedImagePoint: $0) }
        )
    }

    private func gridPoints(side: Int) -> [CGPoint] {
        (1...side).flatMap { row in
            (1...side).map { column in
                CGPoint(x: Double(column) / Double(side + 1), y: Double(row) / Double(side + 1))
            }
        }
    }

    /// The document as it is stored, nil when there is none or it cannot be read.
    func storedDocument(projectID: UUID, roomID: UUID) async -> ScanAlignmentDocument? {
        guard let url = await store.artifactURL(.scanAlignment, projectID: projectID, roomID: roomID),
              let data = try? Data(contentsOf: url),
              let document = try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data),
              document.roomID == roomID else {
            return nil
        }
        return document
    }

    func save(_ document: ScanAlignmentDocument, projectID: UUID) async throws {
        let data = try JSONCoding.encoder().encode(document)
        try await store.saveArtifact(data, kind: .scanAlignment, projectID: projectID, roomID: document.roomID)
    }

    /// Saves the document and locks or unlocks placing accordingly. If the document cannot be
    /// saved the room has no result of the check, and placing stays locked.
    @discardableResult
    func record(_ document: ScanAlignmentDocument, projectID: UUID) async -> ScanAlignmentDocument? {
        do {
            try await save(document, projectID: projectID)
            sessionManager.setPlacementBlock(message: ScanRules.placementBlockMessage(for: document))
            return document
        } catch {
            AppLog.scan.error("scan-alignment.json could not be saved: \(String(describing: error), privacy: .public)")
            sessionManager.setPlacementBlock(message: ScanRules.placementBlockMessage(for: nil))
            return nil
        }
    }

    /// Records "Continue Anyway" (suspect) or "Continue" (not checked). `blockMessage` is nil
    /// when placing is unlocked, and the text for the user when it stays locked. A choice that
    /// could not be saved does not unlock anything.
    func recordChoice(
        for document: ScanAlignmentDocument,
        projectID: UUID
    ) async -> (document: ScanAlignmentDocument, blockMessage: String?) {
        var chosen = document
        switch document.result.verdict {
        case .suspect:
            chosen.userOverride = true
        case .insufficientData:
            chosen.acknowledgedUnchecked = true
        case .aligned:
            break
        }
        var wasSaved = true
        do {
            try await save(chosen, projectID: projectID)
        } catch {
            wasSaved = false
            AppLog.scan.error("The choice could not be saved: \(String(describing: error), privacy: .public)")
        }
        let message = ScanRules.placementBlockMessage(afterChoosing: chosen, wasSaved: wasSaved)
        sessionManager.setPlacementBlock(message: message)
        return (wasSaved ? chosen : document, message)
    }

    /// Call before the user may place anything in a room that was scanned earlier in this
    /// session, after `waitForWorldFrame()` returned. Runs the check now if it could not run
    /// after the scan, and locks or unlocks placing. Returns the text for the user when placing
    /// is locked for this room. The decisions are `ScanRules.placementPreparation` and
    /// `ScanRules.documentAfterDelayedCheck`.
    ///
    /// When the session does not hold the frame of this room, the lock is not touched: it
    /// belongs to the room the session holds. Nothing can be placed in this room then anyway.
    @discardableResult
    func prepareForPlacement(projectID: UUID, roomID: UUID) async -> String? {
        var document = await storedDocument(projectID: projectID, roomID: roomID)
        func preparation() -> ScanRules.PlacementPreparation {
            ScanRules.placementPreparation(
                document: document,
                sessionHoldsThisRoom: sessionManager.activeRoomID == roomID,
                frameState: sessionManager.worldFrameState
            )
        }

        if preparation() == .runCheck, let pending = document,
           let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID) {
            let result = ScanAlignmentCheck.evaluate(samples: samplesAfterSwitch().all, geometry: geometry)
            let checked = ScanRules.documentAfterDelayedCheck(previous: pending, result: result, at: Date())
            AppLog.scan.info("Scan alignment checked later: \(result.verdict.rawValue, privacy: .public), \(result.agreeingCount, privacy: .public) of \(result.sampleCount, privacy: .public) wall samples agree")
            if checked != pending {
                // If it cannot be saved, the room keeps the document that says "not checked".
                document = (try? await save(checked, projectID: projectID)) == nil ? pending : checked
            }
        }

        // The session may have moved on to another room while this function waited.
        guard sessionManager.activeRoomID == roomID else {
            return ScanRules.placementBlockMessage(for: document)
        }
        let message = ScanRules.placementBlockMessage(for: document)
        sessionManager.setPlacementBlock(message: message)
        return message
    }
}
