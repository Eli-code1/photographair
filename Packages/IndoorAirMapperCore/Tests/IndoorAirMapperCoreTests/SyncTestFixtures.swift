import Foundation
import simd
import XCTest
@testable import IndoorAirMapperCore

/// Task 81: a room folder on disk the way the app leaves one, for the sync rules.
enum SyncTestFixtures {
    static let deviceID = "DEVICE-1"
    static let projectID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    static let roomID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    static let answerID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
    static let ventID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
    static let samplerID = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
    static let photoID = UUID(uuidString: "66666666-6666-6666-6666-666666666666")!
    static let day = Date(timeIntervalSince1970: 1_791_936_000)
    static let laterDay = Date(timeIntervalSince1970: 1_791_939_600)

    /// Task 94 (code audit TEST-13): the folder goes at the end of the test that made it (`SyncTestFolders`).
    static func temporaryDirectory(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sync-tests-" + name + "-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        SyncTestFolders.shared.removeAtTheEndOfTheTest(url)
        return url
    }

    static func project() -> Project {
        Project(id: projectID, name: "Engineering", site: "Madison", investigator: "A. Researcher", date: day, notes: "first visit", roomIDs: [roomID], createdAt: day, updatedAt: day)
    }

    static func room() -> RoomRecord {
        RoomRecord(id: roomID, projectID: projectID, name: "Room 214", scanStatus: .complete, scanCompletedAt: laterDay, createdAt: day, updatedAt: laterDay)
    }

    static func annotations() throws -> RoomAnnotations {
        let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: false, markedDuringScan: true)
        let vent = HVACAnnotation(
            id: ventID, type: .supply, transform: try SpatialTransform(translation: SIMD3(1, 2.5, -3)), widthMeters: 0.6, heightMeters: 0.3,
            detectionMethod: .visionAutomatic, userConfirmed: true, createdAt: day, updatedAt: day, provenance: provenance,
            plateTiltDegrees: 30
        )
        let samplerProvenance = AnnotationProvenance(placementMethod: .manualEntry, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        let sampler = SamplerAnnotation(id: samplerID, samplerID: "S1", samplerType: "AerosolSense", transform: try SpatialTransform(translation: SIMD3(0.5, 1.2, 0.25)), createdAt: day, updatedAt: day, provenance: samplerProvenance)
        let photo = PhotoAnnotation(id: photoID, roomID: roomID, relativePath: "photos/001.heic", category: .roomOverview, capturedAt: laterDay, cameraTransform: try SpatialTransform(translation: SIMD3(7, 8, 9)))
        return RoomAnnotations(roomID: roomID, samplers: [sampler], hvac: [vent], photos: [photo])
    }

    static func scanSidecar() -> DatasetFrameSidecar {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4(1, 2, 3, 1)
        return DatasetFrameSidecar(secondsSinceScanStart: 12.5, savedAt: laterDay, scanStartedAt: day, cameraTransform: pose, intrinsics: nil, imageWidth: 1920, imageHeight: 1440)
    }

    static func answeredSidecar() -> HVACAnsweredPictureSidecar {
        let entry = HVACAnswerEntry(
            id: answerID, date: laterDay, projectID: projectID, roomID: roomID, outcome: .confirmed, assignedType: .supply,
            facts: HVACAnswerFacts(surfaceContext: .ceiling), candidateID: UUID()
        )
        return HVACAnsweredPictureSidecar(entry: entry)
    }

    /// A room folder with one of everything, a scan picture without its sidecar, a temporary file
    /// and the record itself, which all stay out.
    @discardableResult
    static func writeRoom(into room: URL) throws -> URL {
        let manager = FileManager.default
        let encoder = JSONCoding.encoder()
        try encoder.encode(self.room()).write(to: room.appendingPathComponent("room.json"))
        try encoder.encode(try annotations()).write(to: room.appendingPathComponent("annotations.json"))
        try Data("{\"candidates\":[]}".utf8).write(to: room.appendingPathComponent("hvac-candidates.json"))
        try Data("half written".utf8).write(to: room.appendingPathComponent("room.json.tmp-ABC"))
        try Data("{}".utf8).write(to: room.appendingPathComponent(SendRecord.fileName))
        try Data("ds".utf8).write(to: room.appendingPathComponent(".DS_Store"))
        let frames = room.appendingPathComponent(DatasetFrames.folderName, isDirectory: true)
        try manager.createDirectory(at: frames, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: frames.appendingPathComponent("frame-0001.jpg"))
        try encoder.encode(scanSidecar()).write(to: frames.appendingPathComponent("frame-0001.json"))
        try Data("no sidecar".utf8).write(to: frames.appendingPathComponent("frame-0002.jpg"))
        let answered = room.appendingPathComponent(HVACAnsweredPictures.folderName, isDirectory: true)
        try manager.createDirectory(at: answered, withIntermediateDirectories: true)
        try Data("answered picture".utf8).write(to: answered.appendingPathComponent(answerID.uuidString + ".jpg"))
        try encoder.encode(answeredSidecar()).write(to: answered.appendingPathComponent(answerID.uuidString + ".json"))
        let photos = room.appendingPathComponent("photos", isDirectory: true)
        try manager.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data("a photo".utf8).write(to: photos.appendingPathComponent("001.heic"))
        try Data("world map bytes".utf8).write(to: room.appendingPathComponent(RoomArtifact.worldMap.fileName))
        try Data("usdz bytes".utf8).write(to: room.appendingPathComponent(RoomArtifact.usdz.fileName))
        return room
    }

    static func roomFiles(in room: URL) -> [SyncFile] {
        SyncManifest.files(forRoomDirectory: room, deviceID: deviceID, projectID: projectID, roomID: roomID)
    }
}

/// Task 94 (code audit TEST-13): follows which test runs, so each temporary folder of the sync tests is removed when its
/// test ends. XCTest lets an observer be added only on the main thread, so it is added the first time a folder is made
/// there; a folder made before that, or with no test running, goes when the test process ends.
final class SyncTestFolders: NSObject, XCTestObservation, @unchecked Sendable {
    static let shared = SyncTestFolders()

    private let lock = NSLock()
    private var observing = false
    private var running: [XCTestCase] = []
    private var leftOver: [URL] = []

    private override init() {
        super.init()
        atexit { SyncTestFolders.shared.removeLeftOver() }
    }

    /// Adds the observer, once, when called on the main thread.
    func observe() {
        guard Thread.isMainThread, lock.withLock({ !observing }) else { return }
        lock.withLock { observing = true }
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        lock.withLock { running.append(testCase) }
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        lock.withLock { running.removeAll { $0 === testCase } }
    }

    func testBundleDidFinish(_ testBundle: Bundle) {
        removeLeftOver()
    }

    func removeLeftOver() {
        let urls = lock.withLock { () -> [URL] in
            defer { leftOver.removeAll() }
            return leftOver
        }
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    func removeAtTheEndOfTheTest(_ url: URL) {
        observe()
        if let test = lock.withLock({ running.last }) {
            test.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        } else {
            lock.withLock { leftOver.append(url) }
        }
    }
}
