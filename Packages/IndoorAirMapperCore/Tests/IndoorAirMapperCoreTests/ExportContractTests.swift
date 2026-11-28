import XCTest
@testable import IndoorAirMapperCore

final class ExportContractTests: XCTestCase {
    func testRoomArtifactFileNames() {
        XCTAssertEqual(RoomArtifact.capturedRoom.fileName, "captured-room.json")
        XCTAssertEqual(RoomArtifact.capturedRoomData.fileName, "captured-room-data.json")
        XCTAssertEqual(RoomArtifact.usdz.fileName, "room.usdz")
        XCTAssertEqual(RoomArtifact.worldMap.fileName, "world-map.arworldmap")
        XCTAssertEqual(RoomArtifact.hvacCandidates.fileName, "hvac-candidates.json")
        XCTAssertEqual(RoomArtifact.scanAlignment.fileName, "scan-alignment.json")
        XCTAssertEqual(RoomArtifact.worldMapRecord.fileName, "world-map.json")
        XCTAssertEqual(RoomArtifact.scanMarks.fileName, "hvac-scan-marks.json")
        XCTAssertEqual(RoomArtifact.levelPoints.fileName, "level-points.json")
        XCTAssertEqual(RoomArtifact.allCases.count, 9)
    }

    func testValidationReportPassesOnlyWhenEveryCheckPasses() {
        let good = ExportCheck(name: "manifest.json exists", passed: true)
        let bad = ExportCheck(name: "annotations.json parses", passed: false, detail: "annotations.json failed validation.")

        XCTAssertTrue(ExportValidationReport(checks: [good, good]).passed)
        XCTAssertFalse(ExportValidationReport(checks: [good, bad]).passed)
    }

    func testValidationReportWithNoChecksDoesNotPass() {
        XCTAssertFalse(ExportValidationReport(checks: []).passed)
    }
}
