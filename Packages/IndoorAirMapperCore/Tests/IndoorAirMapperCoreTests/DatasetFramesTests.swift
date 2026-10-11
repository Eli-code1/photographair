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
            frameTimestamp: 1234.5, savedAt: Date(timeIntervalSince1970: 0), scanStartedAt: Date(timeIntervalSince1970: 0),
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
        XCTAssertEqual(object["frameTimestamp"] as? Double, 1234.5)
        // Without a verified pose the sidecar says so.
        var unverified = sidecar
        unverified.cameraTransform = nil
        let unverifiedData = try JSONCoding.encoder().encode(unverified)
        XCTAssertEqual(try JSONCoding.decoder().decode(DatasetFrameSidecar.self, from: unverifiedData), unverified)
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
            frameTimestamp: 1, savedAt: Date(), scanStartedAt: Date(), cameraTransform: nil, intrinsics: nil, imageWidth: 1920, imageHeight: 1440
        )
        try DatasetFrames.write(jpeg: Data([0xFF, 0xD8, 0xFF]), sidecar: sidecar, number: 1, roomDirectory: roomDirectory)

        let result = try await makeService(store).exportProject(id: project.id)

        let paths = try reader(result).entries.map(\.path)
        XCTAssertFalse(paths.contains { $0.contains("dataset-frames") || $0.contains("frame-0001") }, "\(paths)")
        let readme = ExportReadme.text(projectName: "Test", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertFalse(readme.contains("dataset"), "the README does not name them")
    }
}
