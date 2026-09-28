import XCTest
@testable import IndoorAirMapperCore

final class ErrorMessageTests: XCTestCase {
    private var everyError: [any LocalizedError] {
        let id = UUID()
        return [
            ScanError.unsupportedDevice,
            ScanError.cameraPermissionDenied,
            ScanError.trackingFailed,
            ScanError.roomProcessingFailed(reason: "RoomPlan stopped"),
            PlacementError.raycastMissed,
            PlacementError.trackingTooPoor,
            PlacementError.invalidTransform,
            PersistenceError.projectNotFound(id),
            PersistenceError.roomNotFound(id),
            PersistenceError.unsupportedSchemaVersion(found: 99, file: "project.json"),
            PersistenceError.corruptFile(file: "annotations.json"),
            PersistenceError.writeFailed(file: "room.json", reason: "disk full"),
            PersistenceError.invalidData(reason: "Project name is required."),
            ExportError.failedToEncodeMetadata(file: "manifest.json"),
            ExportError.failedToExportRoom(roomName: "214"),
            ExportError.failedToCreateArchive(reason: "disk full"),
            ExportError.validationFailed(details: ["annotations.json failed validation."]),
        ]
    }

    func testRaycastMissedUsesSpecText() throws {
        let message = try XCTUnwrap(PlacementError.raycastMissed.errorDescription)
        XCTAssertTrue(message.contains("Couldn't determine that 3D position."))
        XCTAssertTrue(message.contains("Move closer or aim at a visible surface near the sampler and try again."))
    }

    func testTrackingTooPoorSaysWhatToDoInPlainWords() throws {
        // The owner's ruling replaces the text of spec §137: no "tracking" on screen.
        let message = try XCTUnwrap(PlacementError.trackingTooPoor.errorDescription)
        XCTAssertTrue(message.contains("The iPad lost its place in the room."))
        XCTAssertTrue(message.contains("Point it at a part of the room you already scanned."))
        XCTAssertFalse(message.lowercased().contains("tracking"))
    }

    func testValidationFailedListsDetails() throws {
        let message = try XCTUnwrap(ExportError.validationFailed(details: ["annotations.json failed validation."]).errorDescription)
        XCTAssertTrue(message.contains("Export could not be completed."))
        XCTAssertTrue(message.contains("annotations.json failed validation."))
    }

    func testFailedToExportRoomSaysProjectIsStillSaved() throws {
        let message = try XCTUnwrap(ExportError.failedToExportRoom(roomName: "214").errorDescription)
        XCTAssertTrue(message.contains("The room model could not be added to the export package."))
        XCTAssertTrue(message.contains("Your project is still saved."))
        XCTAssertTrue(message.contains("214"))
    }

    func testFailedToExportRoomNamesTheRoomFirstAndKeepsTheTwoParagraphsTogether() throws {
        let message = try XCTUnwrap(ExportError.failedToExportRoom(roomName: "Room 214").errorDescription)
        XCTAssertEqual(message.components(separatedBy: "\n\n"), [
            "Room: Room 214",
            "The room model could not be added to the export package.",
            "Your project is still saved.",
            "Try exporting again.",
        ])
    }

    func testUnsupportedDeviceUsesSpecText() throws {
        let message = try XCTUnwrap(ScanError.unsupportedDevice.errorDescription)
        XCTAssertTrue(message.contains("requires a LiDAR-equipped"))
        XCTAssertTrue(message.contains("Indoor Air Mapper requires a LiDAR-equipped iPad for spatial room scanning."))
    }

    func testEveryErrorHasANonEmptyDescription() {
        for error in everyError {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, "\(error)")
        }
    }

    func testNoErrorDescriptionContainsAnEmDash() {
        for error in everyError {
            XCTAssertFalse((error.errorDescription ?? "").contains("\u{2014}"), "\(error)")
        }
    }

    func testInvalidDataReadsAsSentencesWithAndWithoutAPeriodInTheReason() throws {
        let expected = "The change could not be saved: The width is not a number. Nothing was changed."
        for reason in ["The width is not a number.", "The width is not a number", "  The width is not a number \n"] {
            let message = try XCTUnwrap(PersistenceError.invalidData(reason: reason).errorDescription)
            XCTAssertTrue(message.hasPrefix(expected), message)
        }
        for reason in ["Is the width a number?", "The width is not a number!"] {
            let message = try XCTUnwrap(PersistenceError.invalidData(reason: reason).errorDescription)
            XCTAssertTrue(message.hasPrefix("The change could not be saved: \(reason) Nothing was changed."), message)
        }
    }
}
