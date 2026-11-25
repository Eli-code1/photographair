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
            ExportError.projectTooLarge,
            ExportError.roomFileUnreadable(roomName: "214", file: "co2-sessions.json"),
        ]
    }

    /// Audit STORE-4: a project past what one ZIP file holds can't be exported however often it is tried, so the
    /// message says what it is instead of "Try exporting again".
    func testAProjectTooLargeForOneFileSaysSoAndDoesNotAskToTryAgain() throws {
        let message = try XCTUnwrap(ExportError.projectTooLarge.errorDescription)
        XCTAssertEqual(message, "This project is too large for one export file (a ZIP file holds at most 4 GB and 65,534 files). Your project is still saved, and Export 3D Models Only still works.")
        XCTAssertEqual(ExportService.archiveError(for: ZipArchiveError.tooLarge("x")), .projectTooLarge)
        XCTAssertEqual(ExportService.archiveError(for: ZipArchiveError.cannotWrite("x")), .failedToCreateArchive(reason: "the ZIP file could not be written"))
    }

    /// Audit STORE-5: any unreadable room file was "the room model", with "Try exporting again" for a file that
    /// stays damaged however often it is tried.
    func testAnUnreadableRoomFileIsNamedAndNotRetried() throws {
        let message = try XCTUnwrap(ExportError.roomFileUnreadable(roomName: "Room 214", file: "co2-sessions.json").errorDescription)
        XCTAssertEqual(message, "The export stopped because co2-sessions.json of Room 214 couldn't be read. Your project is still saved, and that file is still on the iPad.")
    }

    func testRaycastMissedUsesSpecText() throws {
        let message = try XCTUnwrap(PlacementError.raycastMissed.errorDescription)
        XCTAssertTrue(message.contains("The iPad couldn't measure that spot, so nothing was placed."))
        XCTAssertTrue(message.contains("Step back to about arm's length and aim at something solid next to it"))
    }

    func testTrackingTooPoorSaysWhatToDoInPlainWords() throws {
        // The owner's ruling replaces the text of spec §137: no "tracking" on screen.
        let message = try XCTUnwrap(PlacementError.trackingTooPoor.errorDescription)
        XCTAssertTrue(message.contains("The iPad lost its place in the room."))
        XCTAssertTrue(message.contains("Point it back at a part of the room you've already scanned."))
        XCTAssertFalse(message.lowercased().contains("tracking"))
    }

    func testValidationFailedListsDetails() throws {
        let message = try XCTUnwrap(ExportError.validationFailed(details: ["annotations.json failed validation."]).errorDescription)
        XCTAssertTrue(message.contains("The export couldn't be completed."))
        XCTAssertTrue(message.contains("annotations.json failed validation."))
    }

    func testFailedToExportRoomSaysProjectIsStillSaved() throws {
        let message = try XCTUnwrap(ExportError.failedToExportRoom(roomName: "214").errorDescription)
        XCTAssertTrue(message.contains("couldn't be added to the export package."))
        XCTAssertTrue(message.contains("Your project is still saved."))
        XCTAssertTrue(message.contains("214"))
    }

    func testFailedToExportRoomNamesTheRoomInOneParagraph() throws {
        let message = try XCTUnwrap(ExportError.failedToExportRoom(roomName: "Room 214").errorDescription)
        XCTAssertEqual(message, "The room model of Room 214 couldn't be added to the export package. Your project is still saved. Try exporting again.")
    }

    func testUnsupportedDeviceUsesSpecText() throws {
        let message = try XCTUnwrap(ScanError.unsupportedDevice.errorDescription)
        // Design A (review D, E3): one short line, the same as the first screen's headline.
        XCTAssertEqual(message, "This iPad can't scan rooms.")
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
        let expected = "The change couldn't be saved: The width is not a number. Nothing was changed"
        for reason in ["The width is not a number.", "The width is not a number", "  The width is not a number \n"] {
            let message = try XCTUnwrap(PersistenceError.invalidData(reason: reason).errorDescription)
            XCTAssertTrue(message.hasPrefix(expected), message)
        }
        for reason in ["Is the width a number?", "The width is not a number!"] {
            let message = try XCTUnwrap(PersistenceError.invalidData(reason: reason).errorDescription)
            XCTAssertTrue(message.hasPrefix("The change couldn't be saved: \(reason) Nothing was changed"), message)
        }
    }
}
