import Foundation
import XCTest
import IndoorAirMapperCore

final class LocalScanFilesTests: XCTestCase {
    func testSameSecondDoesNotMixRooms() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try LocalScanFiles.saveCapture(Data([1]), under: root, stamp: "same")
        try LocalScanFiles.saveResult([1], in: first)
        let second = try LocalScanFiles.saveCapture(Data([2]), under: root, stamp: "same")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first.appendingPathComponent("capture.json")), Data([1]))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("last-capture.json")), Data([2]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.appendingPathComponent("result.json").path))
        XCTAssertThrowsError(try LocalScanFiles.saveResult([Double.nan], in: first))
        XCTAssertEqual(try Data(contentsOf: first.appendingPathComponent("result.json")), Data("[1]".utf8))
    }

    func testMissingDirectoryReportsWriteFailure() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try LocalScanFiles.saveResult([1], in: root))
    }
}
