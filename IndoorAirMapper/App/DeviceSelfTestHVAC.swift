#if DEBUG
// Debug builds only. The `hvac` mode of DeviceSelfTest: proves the automatic HVAC pipeline on a
// real iPad that nobody moves. There may be no vent in view, so this checks the PIPELINE, not
// whether vents are found: frames arrive at the throttled rate, Vision runs off the main thread,
// no frame is kept (memory stays flat), rectangles are projected with four raycasts, observations
// reach the tracker, and stable candidates are published and saved.

import Darwin
import Foundation
import IndoorAirMapperCore
import os

extension DeviceSelfTest {
    static let hvacObserveSeconds = 60.0

    func runHVAC() async throws {
        let pipeline = environment.hvacPipeline
        emit("hvac featureFlag automaticHVACDetection=\(environment.featureFlags.automaticHVACDetection) "
            + "trainingCapture=\(environment.featureFlags.hvacTrainingDataCapture)")
        pipeline.recordsCenterCheck = true
        defer { pipeline.recordsCenterCheck = false }

        let project = try await makeProject()
        let scan = try await scanRoom(named: "HVAC Self Test Room", in: project, captureSeconds: Self.shortCaptureSeconds)
        let roomID = scan.model.roomID
        emit("hvac duringScan \(Self.describe(pipeline.stats, trackedCount: pipeline.memory[roomID]?.tracker.candidates.count, stableCount: pipeline.stableCandidates.count))")
        guard case .complete(let completion) = scan.model.phase else {
            throw SelfTestFailure("scan did not complete, phase=\(SelfTestText.describe(scan.model.phase))")
        }
        emit("hvac scanComplete alignment=\(completion.verdict?.rawValue ?? "none") placementBlocked=\(completion.placementBlockMessage != nil)")
        // Placing may stay locked (for example a suspect scan). The pipeline must keep gathering
        // candidates anyway, through its own raycast entry point (docs/AR-SESSION-RULES.md rule 7).
        if !pipeline.isRunning {
            pipeline.resume(projectID: project.id, roomID: roomID)
        }
        emit("hvac pipelineRunning=\(pipeline.isRunning) placementAllowed=\(environment.arSessionManager.isPlacementAllowed) "
            + "samplingAllowed=\(environment.arSessionManager.isSamplingAllowed(tracking: environment.arSessionManager.trackingCondition)) "
            + "activeRoomMatches=\(environment.arSessionManager.activeRoomID == roomID)")

        let baseline = pipeline.stats.framesAnalyzed
        let start = Date()
        var memorySamples: [UInt64] = []
        while Date().timeIntervalSince(start) < Self.hvacObserveSeconds {
            try await Task.sleep(for: .seconds(10))
            let resident = Self.residentBytes()
            memorySamples.append(resident)
            emit("hvac t=\(Int(Date().timeIntervalSince(start)))s residentMB=\(Self.megabytes(resident)) "
                + "availableMB=\(Self.megabytes(UInt64(os_proc_available_memory()))) "
                + Self.describe(pipeline.stats, trackedCount: pipeline.memory[roomID]?.tracker.candidates.count, stableCount: pipeline.stableCandidates.count))
            if let error = pipeline.lastError { throw SelfTestFailure("pipeline stopped: \(error)") }
        }
        let stats = pipeline.stats
        let elapsed = Date().timeIntervalSince(start)
        emit("hvac rate framesAnalyzedPerSecond=\(String(format: "%.2f", Double(stats.framesAnalyzed - baseline) / elapsed)) "
            + "limitPerSecond=\(String(format: "%.2f", 1 / HVACDetectionConstants.frameIntervalSeconds))")
        if let first = memorySamples.first, let last = memorySamples.last {
            emit("hvac memory firstMB=\(Self.megabytes(first)) lastMB=\(Self.megabytes(last)) "
                + "growthMB=\(String(format: "%.1f", (Double(last) - Double(first)) / 1_048_576))")
        }
        emit("hvac shapes minimumAspectRatio=\(RectangleDetectionSettings.minimumAspectRatio) "
            + "rectanglesPerAnalyzedFrame=\(Self.format(stats.framesAnalyzed > 0 ? Double(stats.rectanglesDetected) / Double(stats.framesAnalyzed) : nil))")
        emit("hvac detectionOffMainThread=\(stats.detectionsOnMainThread == 0) "
            + "detectionMs mean=\(Self.format(stats.detectionMilliseconds.mean)) max=\(Self.format(stats.detectionMilliseconds.maximum)) "
            + "raycastMsPerFrame mean=\(Self.format(stats.raycastMilliseconds.mean)) max=\(Self.format(stats.raycastMilliseconds.maximum)) "
            + "thumbnailMsPerFrame mean=\(Self.format(stats.thumbnailMilliseconds.mean)) max=\(Self.format(stats.thumbnailMilliseconds.maximum))")
        emit("hvac thumbnailsInMemory count=\(pipeline.thumbnails.count) totalKB=\(String(format: "%.1f", Double(pipeline.thumbnailMemoryBytes) / 1024)) "
            + "trackedCandidates=\(pipeline.memory[roomID]?.tracker.candidates.count ?? 0)")
        emit("hvac cornerMappingCheck count=\(stats.centerCheckMeters.count) "
            + "centerDistanceM mean=\(Self.format(stats.centerCheckMeters.mean, digits: 3)) max=\(Self.format(stats.centerCheckMeters.maximum, digits: 3)) "
            + "within\(Int(HVACPipelineStats.centerCheckToleranceMeters * 100))cm=\(stats.centerChecksWithinTolerance) "
            + "unflippedCount=\(stats.unflippedCenterCheckMeters.count) unflippedDistanceM mean=\(Self.format(stats.unflippedCenterCheckMeters.mean, digits: 3))")

        let stable = pipeline.stableCandidates
        pipeline.stop()
        await pipeline.saveTask?.value
        await reportSavedCandidates(projectID: project.id, roomID: roomID, expected: stable)
        emit("hvac saves succeeded=\(pipeline.stats.savesSucceeded) failed=\(pipeline.stats.savesFailed)")
    }

    private func reportSavedCandidates(projectID: UUID, roomID: UUID, expected: [HVACCandidate]) async {
        // Where to copy the thumbnails from, relative to the app's data container.
        emit("hvac thumbnailFolder Library/Application Support/Projects/\(projectID.uuidString)/rooms/\(roomID.uuidString)/candidate-thumbnails/")
        guard let url = await store.artifactURL(.hvacCandidates, projectID: projectID, roomID: roomID) else {
            emit("hvac savedFile present=false")
            return
        }
        do {
            let document = try HVACCandidatesDocument.decode(from: Data(contentsOf: url))
            emit("hvac savedFile present=true schemaVersion=\(document.schemaVersion) roomMatches=\(document.roomID == roomID) "
                + "candidates=\(document.candidates.count) matchesPublished=\(document.candidates.map(\.id) == expected.map(\.id))")
            for candidate in document.candidates {
                emit("hvac savedCandidate center=\(SelfTestText.describe(candidate.center.simd)) normal=\(SelfTestText.describe(candidate.normal.simd)) "
                    + "size=\(Self.format(Double(candidate.widthMeters)))x\(Self.format(Double(candidate.heightMeters))) observations=\(candidate.observationCount) "
                    + "spread=\(Self.format(Double(candidate.positionSpreadMeters), digits: 3)) grille=\(Self.format(candidate.meanGrilleScore))")
                // Numbers only: a thumbnail is a camera image of the room and is never printed.
                let file = await store.candidateThumbnailURL(candidateID: candidate.id, projectID: projectID, roomID: roomID)
                let bytes = file.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
                let info = document.thumbnail(for: candidate.id)
                emit("hvac savedThumbnail fileExists=\(file != nil) bytes=\(bytes.map(String.init) ?? "none") "
                    + "pixels=\(info.map { "\($0.pixelWidth)x\($0.pixelHeight)" } ?? "none") orientation=\(info?.orientation.rawValue ?? "none") "
                    + "confidence=\(info.map { String(format: "%.2f", $0.visionConfidence) } ?? "none")")
            }
        } catch {
            emit("hvac savedFile present=true readable=false reason=\(SelfTestText.oneLine(String(describing: error)))")
        }
    }

    private static func describe(_ stats: HVACPipelineStats, trackedCount: Int?, stableCount: Int) -> String {
        "framesRead=\(stats.framesRead) framesAnalyzed=\(stats.framesAnalyzed) "
            + "skippedBusy=\(stats.skipCount(.skipBusy)) skippedSamplingNotAllowed=\(stats.skipCount(.skipSamplingNotAllowed)) "
            + "skippedOtherRoom=\(stats.skipCount(.skipOtherRoom)) skippedTrackingNotNormal=\(stats.skipCount(.skipTrackingNotNormal)) "
            + "skippedNoNewFrame=\(stats.skipCount(.skipNoNewFrame)) droppedAfterDetection=\(stats.resultsDroppedAfterDetection) "
            + "rectanglesDetected=\(stats.rectanglesDetected) rectanglesWith4CornerHits=\(stats.rectanglesWithFourCornerHits) "
            + "observationsIngested=\(stats.observationsIngested) candidatesTracking=\(trackedCount.map(String.init) ?? "none") "
            + "candidatesStable=\(stableCount)"
    }

    /// Resident memory of this process, from the kernel.
    private static func residentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }

    private static func megabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f", Double(bytes) / 1_048_576)
    }

    private static func format(_ value: Double?, digits: Int = 1) -> String {
        value.map { String(format: "%.\(digits)f", $0) } ?? "none"
    }
}
#endif
