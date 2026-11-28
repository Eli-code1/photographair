import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 59, point 3: with the switch on, a scan saves one camera picture every 2 seconds, at most
/// 150, into the room folder under dataset-frames/, each with a sidecar of its time and the
/// camera's pose. They are the owner's raw pictures: never in the export.
final class DatasetFramesTests: ExportServiceTestCase {
    func testOnePictureEveryTwoSecondsAndAtMost150() {
        var schedule = DatasetFrameSchedule()
        XCTAssertEqual(DatasetFrames.intervalSeconds, 2)
        XCTAssertEqual(DatasetFrames.maximumPerScan, 150)
        XCTAssertEqual(DatasetFrames.jpegQuality, 0.85)
        XCTAssertTrue(schedule.isDue(at: 10), "the first frame of a scan")
        schedule.didSave(at: 10)
        XCTAssertFalse(schedule.isDue(at: 11.9))
        XCTAssertTrue(schedule.isDue(at: 12))
        schedule.didSave(at: 12)
        XCTAssertEqual(schedule.savedCount, 2)
        for second in 1...148 { schedule.didSave(at: 12 + Double(second) * 2) }
        XCTAssertEqual(schedule.savedCount, 150)
        XCTAssertFalse(schedule.isDue(at: 10_000), "150 per scan")
        XCTAssertFalse(DatasetFrameSchedule().isDue(at: .nan))
    }

    func testTheFilesAreNumberedPairsInTheRoomFolder() throws {
        XCTAssertEqual(DatasetFrames.folderName, "dataset-frames")
        XCTAssertEqual(DatasetFrames.baseName(number: 7), "frame-0007")
        let roomDirectory = root.appendingPathComponent("room", isDirectory: true)
        XCTAssertNil(DatasetFrames.savedCount(inRoomDirectory: roomDirectory), "no folder, no line")
        XCTAssertEqual(DatasetFrames.highestNumber(inRoomDirectory: roomDirectory), 0)

        let transform = simd_float4x4(diagonal: SIMD4(1, 1, 1, 1))
        let sidecar = DatasetFrameSidecar(
            secondsSinceScanStart: 12.5, savedAt: Date(timeIntervalSince1970: 0), scanStartedAt: Date(timeIntervalSince1970: 0),
            cameraTransform: transform, intrinsics: simd_float3x3(diagonal: SIMD3(1500, 1500, 1)), imageWidth: 1920, imageHeight: 1440
        )
        try DatasetFrames.write(jpeg: Data([0xFF, 0xD8, 0xFF]), sidecar: sidecar, number: 1, roomDirectory: roomDirectory)
        try DatasetFrames.write(jpeg: Data([0xFF, 0xD8, 0xFF]), sidecar: sidecar, number: 2, roomDirectory: roomDirectory)
        // A picture without its sidecar is not counted.
        try Data([0xFF]).write(to: roomDirectory.appendingPathComponent("dataset-frames/frame-0003.jpg"))
        XCTAssertEqual(DatasetFrames.savedCount(inRoomDirectory: roomDirectory), 2)
        XCTAssertEqual(DatasetFrames.highestNumber(inRoomDirectory: roomDirectory), 3)

        let data = try Data(contentsOf: roomDirectory.appendingPathComponent("dataset-frames/frame-0001.json"))
        let read = try JSONCoding.decoder().decode(DatasetFrameSidecar.self, from: data)
        XCTAssertEqual(read, sidecar)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((object["cameraTransform"] as? [Double])?.count, 16)
        XCTAssertEqual(object["secondsSinceScanStart"] as? Double, 12.5)
        XCTAssertNil(object["frameTimestamp"], "the time since the iPad started stays on the iPad")
        XCTAssertEqual(object["schemaVersion"] as? Int, 2)
        // Without a verified pose the sidecar says so.
        var unverified = sidecar
        unverified.cameraTransform = nil
        let unverifiedData = try JSONCoding.encoder().encode(unverified)
        XCTAssertEqual(try JSONCoding.decoder().decode(DatasetFrameSidecar.self, from: unverifiedData), unverified)
    }

    /// Task 139 (store recheck, pass 17): a picture still being written when Scan Again starts had a number the new scan
    /// read from the folder as free, so the two scans wrote the same file. A number once handed out is never handed out
    /// again for the room, whether or not its file is on disk yet.
    func testANumberHandedOutBeforeItsFileIsWrittenIsNotHandedOutAgain() throws {
        let roomDirectory = root.appendingPathComponent("room-numbers", isDirectory: true)
        let numbers = DatasetFrameNumbers()
        XCTAssertEqual(numbers.next(inRoomDirectory: roomDirectory), 1, "an empty room starts at 1")
        // The first scan's picture 1 is not on disk yet when the next scan starts: the next scan goes on at 2.
        XCTAssertEqual(numbers.next(inRoomDirectory: roomDirectory), 2)
        let sidecar = DatasetFrameSidecar(
            secondsSinceScanStart: 0, savedAt: Date(timeIntervalSince1970: 0), scanStartedAt: Date(timeIntervalSince1970: 0),
            cameraTransform: nil, intrinsics: nil, imageWidth: 4, imageHeight: 3
        )
        try DatasetFrames.write(jpeg: Data([0xFF, 0xD8, 0xFF]), sidecar: sidecar, number: 1, roomDirectory: roomDirectory)
        XCTAssertEqual(numbers.next(inRoomDirectory: roomDirectory), 3, "a file on disk below what was handed out changes nothing")
        // Another room counts on its own; a room with pictures from an earlier launch goes on after them.
        let other = root.appendingPathComponent("room-other", isDirectory: true)
        try DatasetFrames.write(jpeg: Data([0xFF, 0xD8, 0xFF]), sidecar: sidecar, number: 41, roomDirectory: other)
        XCTAssertEqual(numbers.next(inRoomDirectory: other), 42)
        XCTAssertEqual(numbers.next(inRoomDirectory: roomDirectory), 4)
    }

    func testNumbersAskedForAtOnceAreAllDifferent() {
        let roomDirectory = root.appendingPathComponent("room-at-once", isDirectory: true)
        let numbers = DatasetFrameNumbers()
        let lock = NSLock()
        var seen: [Int] = []
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            let number = numbers.next(inRoomDirectory: roomDirectory)
            lock.lock(); seen.append(number); lock.unlock()
        }
        XCTAssertEqual(Set(seen).count, 200)
        XCTAssertEqual(seen.max(), 200)
    }

    func testTheRoomScreenLine() {
        XCTAssertEqual(DatasetFrames.switchTitle, "Save scan pictures for the dataset")
        XCTAssertEqual(DatasetFrames.savedLine(count: 12), "12 scan pictures saved for the dataset.")
        XCTAssertEqual(DatasetFrames.savedLine(count: 1), "1 scan picture saved for the dataset.")
        XCTAssertEqual(DatasetFrames.savedLine(count: 0), "0 scan pictures saved for the dataset.")
        XCTAssertEqual(AppMessage.roomDatasetPictures.kind, .information)
        XCTAssertEqual(AppMessage.roomDatasetPictures.place, .roomScreen)
        XCTAssertEqual(AppMessage.roomDatasetPictures.texts, [DatasetFrames.savedLine(count: 12)])
    }

    func testTheExportLeavesTheDatasetPicturesOut() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let folder = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let roomDirectory = try XCTUnwrap(folder)
        let sidecar = DatasetFrameSidecar(
            secondsSinceScanStart: 1, savedAt: Date(), scanStartedAt: Date(), cameraTransform: nil, intrinsics: nil, imageWidth: 1920, imageHeight: 1440
        )
        try DatasetFrames.write(jpeg: Data([0xFF, 0xD8, 0xFF]), sidecar: sidecar, number: 1, roomDirectory: roomDirectory)

        let result = try await makeService(store).exportProject(id: project.id)

        let paths = try reader(result).entries.map(\.path)
        XCTAssertFalse(paths.contains { $0.contains("dataset-frames") || $0.contains("frame-0001") }, "\(paths)")
        let readme = ExportReadme.text(projectName: "Test", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertFalse(readme.contains("dataset"), "the README does not name them")
    }

    // MARK: Task b98 (App Store review N11): no time since the iPad started in a sidecar

    func testTheSidecarSaysTheSecondsSinceTheScanStarted() {
        // ARFrame.timestamp counts from the iPad's start, so only the difference goes in the sidecar.
        XCTAssertEqual(DatasetFrameSidecar.secondsSinceScanStart(frameTimestamp: 5012.25, scanStartedUptime: 5000), 12.25, accuracy: 0.0001)
        // A camera image taken a hair before the recorder started counts as the start.
        XCTAssertEqual(DatasetFrameSidecar.secondsSinceScanStart(frameTimestamp: 4999.98, scanStartedUptime: 5000), 0)
    }

    func testASidecarWrittenBeforeTask98StillReads() throws {
        let old = """
        {"schemaVersion":1,"frameTimestamp":81234.5,"savedAt":"2026-11-01T10:00:00Z","scanStartedAt":"2026-11-01T09:59:00Z",
         "imageWidth":1920,"imageHeight":1440}
        """
        let read = try JSONCoding.decoder().decode(DatasetFrameSidecar.self, from: Data(old.utf8))
        XCTAssertEqual(read.schemaVersion, 1)
        XCTAssertNil(read.secondsSinceScanStart, "the old value counts from the iPad's start, so it isn't taken as seconds since the scan")
        XCTAssertEqual(read.imageWidth, 1920)
    }

    /// Fix round 1: sync reads the sidecar through `FileStore`, which refuses a version above 1 unless the type declares
    /// its own. Without that the Pictures row lost its pose and time (SyncManifestTests caught it).
    func testTheStoreReadsAVersionTwoSidecar() throws {
        let url = root.appendingPathComponent("frame-0001.json")
        let sidecar = DatasetFrameSidecar(
            secondsSinceScanStart: 3, savedAt: Date(timeIntervalSince1970: 0), scanStartedAt: Date(timeIntervalSince1970: 0),
            cameraTransform: nil, intrinsics: nil, imageWidth: 4, imageHeight: 3
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONCoding.encoder().encode(sidecar).write(to: url)
        XCTAssertEqual(try FileStore().read(DatasetFrameSidecar.self, from: url), sidecar)
    }
}
