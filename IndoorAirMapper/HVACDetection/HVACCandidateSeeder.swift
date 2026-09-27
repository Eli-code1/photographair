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

    /// The in-memory store used by UI tests cannot hand a file back (it has no file URLs), so the
    /// seeded alignment document is also kept here for the review screen. Debug builds only.
    private(set) static var alignmentDocuments: [UUID: ScanAlignmentDocument] = [:]

    /// Where the drawn "vent" sits in the test picture.
    private static let testCorners = [
        HVACThumbnailPoint(x: 0.3, y: 0.3), HVACThumbnailPoint(x: 0.7, y: 0.3),
        HVACThumbnailPoint(x: 0.7, y: 0.7), HVACThumbnailPoint(x: 0.3, y: 0.7),
    ]

    /// A grey "ceiling" with a slatted square in the middle and a big digit, 360 x 270 pixels.
    private static func testImage(label: String) -> (data: Data, width: Int, height: Int)? {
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
            let text = NSAttributedString(string: label, attributes: [.font: UIFont.boldSystemFont(ofSize: 40), .foregroundColor: UIColor.darkGray])
            text.draw(at: CGPoint(x: 12, y: 8))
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
            // The fixture candidates sit exactly on the demo room's saved vents, and the review
            // screen rightly hides candidates at saved HVAC features. So they go into a room of
            // their own, with the demo room's geometry for realistic locations and no annotations.
            let room = try await store.createRoom(projectID: project.id, name: roomName)
            if let geometry = try await store.loadGeometry(projectID: project.id, roomID: demoRoom.id) {
                try await store.saveGeometry(geometry, projectID: project.id, roomID: room.id)
            }
            var document = HVACCandidatesDocument.demo(roomID: room.id)
            // Test pictures drawn in code (no photos are checked in). The third candidate has none,
            // like a candidate from before thumbnails existed.
            for (index, candidate) in document.candidates.prefix(2).enumerated() {
                let orientation: HVACThumbnailOrientation = index == 0 ? .up : .rightEdgeUp
                guard let image = testImage(label: "\(index + 1)") else { continue }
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
            try await store.saveArtifact(JSONCoding.encoder().encode(document), kind: .hvacCandidates, projectID: project.id, roomID: room.id)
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
                carriedThumbnails: document.thumbnails
            )
        } catch {
            AppLog.hvac.error("Demo HVAC candidates could not be seeded: \(String(describing: error), privacy: .public)")
        }
    }
}
#endif
