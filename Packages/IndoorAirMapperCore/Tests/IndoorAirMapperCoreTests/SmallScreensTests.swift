import XCTest
import simd
@testable import IndoorAirMapperCore

/// Design batch E, point 4 (review D, ranks 16, 18, 21): the sampler form, the alert titles, the
/// error texts as one paragraph, and Show in Room framed on the room.
final class SmallScreensTests: XCTestCase {
    // MARK: Rank 16, the sampler form (H1)

    func testAMissingIDIsSaidOnlyOnceSaveWasTapped() {
        let issues = SamplerFormValidator.issues(for: SamplerFormValues.newPlacement(), existingSamplerIDs: [])
        XCTAssertEqual(issues, [.samplerIDRequired])
        XCTAssertEqual(SamplerFormValidator.shownIssues(issues, saveTapped: false), [], "no red line on a form just opened")
        XCTAssertEqual(SamplerFormValidator.shownIssues(issues, saveTapped: true), [.samplerIDRequired])
    }

    func testATakenIDIsSaidAtOnce() {
        let issues = SamplerFormValidator.issues(for: SamplerFormValues(samplerID: "AE-104"), existingSamplerIDs: ["ae-104"])
        XCTAssertEqual(SamplerFormValidator.shownIssues(issues, saveTapped: false), [.duplicateSamplerID("AE-104")], "said once typed, as before")
    }

    // MARK: Rank 18, alert titles and one paragraph (A10, N1, N2)

    func testAlertTitlesSayWhatFailed() {
        XCTAssertEqual(AlertTitles.projectNotDeleted, "Project Not Deleted")
        XCTAssertEqual(HVACCandidateText.errorTitle, AlertTitles.changeNotSaved)
        for title in AlertTitles.all {
            XCTAssertFalse(title.lowercased().contains("something went wrong"), title)
            XCTAssertTrue(title.hasSuffix("Not Loaded") || title.hasSuffix("Not Saved") || title.hasSuffix("Not Deleted") || title.hasSuffix("Not Created") || title.hasSuffix("Not Added"), title)
        }
        XCTAssertEqual(AppMessage.alertTitles.texts, AlertTitles.all)
        // Polish pass 2026-11-16: the two titles the views still wrote themselves.
        XCTAssertTrue(AlertTitles.all.contains("Project Not Created"))
        XCTAssertTrue(AlertTitles.all.contains("Demo Project Not Added"))
    }

    func testErrorTextsAreOneParagraph() {
        let id = UUID()
        let errors: [any LocalizedError] = [
            ScanError.cameraPermissionDenied, ScanError.trackingFailed, ScanError.roomProcessingFailed(reason: "RoomPlan stopped"),
            PlacementError.raycastMissed, PlacementError.trackingTooPoor, PlacementError.invalidTransform,
            PersistenceError.projectNotFound(id), PersistenceError.roomNotFound(id),
            PersistenceError.unsupportedSchemaVersion(found: 99, file: "project.json"), PersistenceError.corruptFile(file: "annotations.json"),
            PersistenceError.writeFailed(file: "room.json", reason: "disk full"), PersistenceError.invalidData(reason: "Project name is required."),
            ExportError.failedToEncodeMetadata(file: "manifest.json"), ExportError.failedToExportRoom(roomName: "214"),
            ExportError.failedToCreateArchive(reason: "disk full"), ExportError.validationFailed(details: ["a.json failed validation.", "b.csv has 3 rows."]),
            RoomModelExportError.projectUnreadable, RoomModelExportError.noModels(roomCount: 2), RoomModelExportError.copyFailed(roomName: "Hall"),
        ]
        for error in errors {
            let text = error.errorDescription ?? ""
            XCTAssertFalse(text.contains("\n"), "\(error): \(text)")
            XCTAssertFalse(text.contains("  "), "\(error): \(text)")
        }
        for text in [HVACCandidateText.saveFailedMessage, HVACCandidateText.loadFailedMessage] {
            XCTAssertFalse(text.contains("\n"), text)
        }
        XCTAssertEqual(ExportError.validationFailed(details: ["a.json failed validation."]).errorDescription,
                       "The export couldn't be completed. a.json failed validation. Your project is still saved. Try exporting again.")
    }

    // MARK: Rank 21, Show in Room opens on the room (I12)

    func testShowInRoomOpensWithTheWholeRoomInView() throws {
        let fov: Float = 50 * .pi / 180
        let aspect: Float = 1.4
        let bundle = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))
        let vent = HVACCandidate(
            center: CodableVector3(SIMD3(3.5, 2.98, 2.5)), normal: CodableVector3(SIMD3(0, -1, 0)), widthMeters: 0.6, heightMeters: 0.6,
            observationCount: 6, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 3, status: .stable
        )
        let camera = HVACCandidateRoomFraming.roomCamera(geometry: bundle.geometry, annotations: bundle.annotations, candidates: [vent], viewportAspect: aspect, verticalFOVRadians: fov)
        let corners = ReviewSceneBounds.framingPoints(geometry: bundle.geometry, annotations: bundle.annotations)
        XCTAssertFalse(corners.isEmpty)
        for point in corners + [vent.center.simd] {
            let projected = try XCTUnwrap(ReviewCameraFraming.project(point, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov))
            XCTAssertLessThanOrEqual(abs(projected.x), 1.0001, "\(point)")
            XCTAssertLessThanOrEqual(abs(projected.y), 1.0001, "\(point)")
        }
        let close = HVACCandidateCameraPose.camera(for: vent, room: bundle.geometry, viewportAspect: aspect, verticalFOVRadians: fov)
        XCTAssertGreaterThan(camera.distance, close.distance, "the first view is farther out than Center")
    }
}
