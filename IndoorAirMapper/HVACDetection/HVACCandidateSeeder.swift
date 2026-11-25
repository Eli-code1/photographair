#if DEBUG
import Foundation
import IndoorAirMapperCore
import UIKit

/// `-seedHVACCandidates` (debug builds only): gives a test room of the demo project the three candidates of the
/// package fixture, so the review screen can be tested in the simulator, where nothing is detected.
@MainActor
enum HVACCandidateSeeder {
    static let launchArgument = "-seedHVACCandidates"
    static let roomName = "HVAC Candidate Test Room"
    /// Also seeds a scan-alignment.json that says "suspect" without the user's override, so the
    /// review screen's warning and disabled Confirm can be tested. Without it the seed says "aligned".
    static let suspectAlignmentArgument = "-seedSuspectAlignment"
    /// Makes every confirm on the review screen fail as a save would, to test the error path.
    static let forceConfirmFailureArgument = "-forceHVACConfirmFailure"
    /// Task 36: the candidate seen but not shown in the middle of the test room's ceiling.
    static let seenFanID = UUID(uuidString: "B3D13A10-0000-4000-8000-000000000060") ?? UUID()
    /// Task 58: with this argument too, one ceiling vent the user dismissed with the X during the scan.
    static let dismissedArgument = "-seedDismissedCandidate"
    static let dismissedID = UUID(uuidString: "B3D13A10-0000-4000-8000-000000000061") ?? UUID()
    /// Task b113: with this argument too, the third candidate (the high wall grille) was answered Not a
    /// Vent before, so it is listed under the others ("Rejected before") and the opener for them shows.
    static let rejectedArgument = "-seedRejectedCandidate"

    /// The in-memory store used by UI tests cannot hand a file back (it has no file URLs), so the
    /// seeded alignment document is also kept here for the review screen. Debug builds only.
    /// Also set by the annotation form harness (debug builds only) for its demo room.
    static var alignmentDocuments: [UUID: ScanAlignmentDocument] = [:]

    /// Where the drawn "vent" sits in the test picture.
    private static let testCorners = [
        HVACThumbnailPoint(x: 0.3, y: 0.3), HVACThumbnailPoint(x: 0.7, y: 0.3),
        HVACThumbnailPoint(x: 0.7, y: 0.7), HVACThumbnailPoint(x: 0.3, y: 0.7),
    ]

    /// A grey "ceiling" with a slatted square in the middle, 360 x 270 pixels. No digits: the
    /// review screen draws the candidate's number itself.
    private static func testImage() -> (data: Data, width: Int, height: Int)? {
        let size = CGSize(width: 360, height: 270)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.82, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let vent = CGRect(x: size.width * 0.3, y: size.height * 0.3, width: size.width * 0.4, height: size.height * 0.4)
            UIColor(white: 0.95, alpha: 1).setFill()
            context.fill(vent)
            UIColor(white: 0.55, alpha: 1).setFill()
            for slat in 0..<6 {
                context.fill(CGRect(x: vent.minX + 6, y: vent.minY + 8 + CGFloat(slat) * vent.height / 6.5, width: vent.width - 12, height: 4))
            }
        }
        guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        return (data, Int(size.width), Int(size.height))
    }

    static func seedIfRequested(arguments: [String], environment: AppEnvironment) async {
        guard arguments.contains(launchArgument) else { return }
        do {
            let store = environment.projectStore
            guard let project = try await store.listProjects().first(where: { $0.project.name == DemoClassroom.projectName })?.project,
                  let demoRoom = try await store.roomSummaries(projectID: project.id).first?.room else {
                AppLog.hvac.error("No demo room to seed HVAC candidates into")
                return
            }
            // Second review of task 99 (M5): only into a test store (or one without files), never the app's own.
            let directory = await store.roomDirectoryURL(projectID: project.id, roomID: demoRoom.id)
            guard HVACCandidateDebugStore.seedsMayWrite(arguments: arguments, directory: directory) else {
                AppLog.hvac.error("HVAC candidates not seeded: not a test store")
                return
            }
            // The fixture candidates sit exactly on the demo room's saved vents, and the review
            // screen rightly hides candidates at saved HVAC features. So they go into a room of
            // their own, with the demo room's geometry for realistic locations and no annotations.
            let room = try await store.createRoom(projectID: project.id, name: roomName)
            let geometry = try await store.loadGeometry(projectID: project.id, roomID: demoRoom.id)
            if let geometry {
                try await store.saveGeometry(geometry, projectID: project.id, roomID: room.id)
            }
            var document = HVACCandidatesDocument.demo(roomID: room.id)
            // Test pictures drawn in code (no photos are checked in). The third candidate has none,
            // like a candidate from before thumbnails existed.
            for (index, candidate) in document.candidates.prefix(2).enumerated() {
                let orientation: HVACThumbnailOrientation = index == 0 ? .up : .rightEdgeUp
                guard let image = testImage() else { continue }
                try await store.saveCandidateThumbnail(image.data, candidateID: candidate.id, projectID: project.id, roomID: room.id)
                document.thumbnails.append(HVACCandidateThumbnailInfo(
                    candidateID: candidate.id,
                    corners: testCorners,
                    orientation: orientation,
                    pixelWidth: image.width,
                    pixelHeight: image.height,
                    visionConfidence: 0.9
                ))
            }
            // Task 36: an exhaust fan the app saw but never offered, in the middle of the ceiling,
            // where the 3D review's ceiling probe places a vent by hand.
            if let geometry, let low = geometry.boundsMin, let high = geometry.boundsMax, let ceilingY = geometry.ceilingY, let image = testImage() {
                let center = (low + high) / 2
                let fan = HVACCandidate(
                    id: seenFanID, center: CodableVector3(x: center.x, y: ceilingY, z: center.z), normal: CodableVector3(x: 0, y: -1, z: 0),
                    widthMeters: 0.23, heightMeters: 0.14, observationCount: 3, positionSpreadMeters: 0.12, meanPlaneFitErrorMeters: 0.005,
                    meanGrilleScore: 0.59, firstSeen: 0, lastSeen: 2, status: .seenNotShown, widthDirection: CodableVector3(x: 1, y: 0, z: 0),
                    setAsideReason: .notSeenEnough
                )
                try await store.saveCandidateThumbnail(image.data, candidateID: fan.id, projectID: project.id, roomID: room.id)
                document.unshownCandidates.append(fan)
                document.thumbnails.append(HVACCandidateThumbnailInfo(
                    candidateID: fan.id, corners: testCorners, orientation: .up,
                    pixelWidth: image.width, pixelHeight: image.height, visionConfidence: 0.9
                ))
            }
            if arguments.contains(dismissedArgument) {
                var dismissed = HVACCandidate(
                    id: dismissedID, center: CodableVector3(x: -0.5, y: 3, z: -1.5), normal: CodableVector3(x: 0, y: -1, z: 0),
                    widthMeters: 0.61, heightMeters: 0.61, observationCount: 6, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.005,
                    meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 2, status: .stable
                )
                // Task 89 offers only what the vent model saw at least twice; a found vent that was dismissed is one,
                // so Bring Back offers it again (as `HVACCandidatesDocument.demo` gives its candidates).
                dismissed.seenByDetector = 2
                document.dismissedDuringScan = [dismissed]
            }
            try await store.saveArtifact(JSONCoding.encoder().encode(document), kind: .hvacCandidates, projectID: project.id, roomID: room.id)
            if arguments.contains(rejectedArgument), let wallGrille = document.candidates.last {
                try await AnnotationEditor(store: store, projectID: project.id, roomID: room.id).rejectCandidate(wallGrille, now: Date())
            }
            let isSuspect = arguments.contains(suspectAlignmentArgument)
            let alignment = ScanAlignmentDocument(
                roomID: room.id,
                checkedAt: Date(),
                result: ScanAlignmentResult(sampleCount: 20, agreeingCount: isSuspect ? 2 : 18, ignoredSampleCount: 0, medianDistanceMeters: isSuspect ? 0.9 : 0.02, verdict: isSuspect ? .suspect : .aligned)
            )
            try await store.saveArtifact(JSONCoding.encoder().encode(alignment), kind: .scanAlignment, projectID: project.id, roomID: room.id)
            alignmentDocuments[room.id] = alignment
            // For the same reason the pipeline also carries the candidates for this session.
            environment.hvacPipeline.memory[room.id] = HVACDetectionPipeline.RoomMemory(
                tracker: HVACCandidateTracker(),
                carried: document.candidates,
                carriedThumbnails: document.thumbnails,
                carriedUnshown: document.unshownCandidates,
                dismissed: document.dismissedDuringScan
            )
        } catch {
            AppLog.hvac.error("Demo HVAC candidates could not be seeded: \(String(describing: error), privacy: .public)")
        }
    }
}
#endif
