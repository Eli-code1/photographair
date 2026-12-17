import XCTest
@testable import IndoorAirMapperCore

/// Task 91 (audit C2): since build 96 a vent tapped during the scan is saved at once, so Scan Again rescanned in place
/// while the room held vents in the old scan's coordinates. The owner's ruling: "redo vents but make sure the user knows
/// that they've been renewed". Only the vents tapped during the scan being replaced are renewed; a room with
/// anything else placed still goes to Scan as New Room.
final class RescanRenewalTests: XCTestCase {
    private let roomID = UUID()
    private let scannedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func vent(tapped: Bool?, createdAfterScan seconds: TimeInterval, photo: UUID? = nil, placement: PlacementMethod = .visionProjection) -> HVACAnnotation {
        HVACAnnotation(
            type: .supply, transform: .identity, detectionMethod: tapped == nil && placement != .visionProjection ? .manual : .visionAutomatic,
            userConfirmed: true, createdAt: scannedAt.addingTimeInterval(seconds), updatedAt: scannedAt.addingTimeInterval(seconds),
            provenance: AnnotationProvenance(
                placementMethod: placement, classificationMethod: .userConfirmed,
                detectionMethod: placement == .visionProjection ? .visionRectangle : .manual, estimated: placement == .visionProjection,
                markedDuringScan: tapped
            ),
            referencePhotoID: photo
        )
    }

    private func photo(_ id: UUID, path: String) -> PhotoAnnotation {
        PhotoAnnotation(id: id, roomID: roomID, relativePath: path, category: .hvac, capturedAt: scannedAt.addingTimeInterval(5))
    }

    func testTheVentsTappedInThisScanAreRenewedWithTheirPictures() {
        let picture = UUID()
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [vent(tapped: true, createdAfterScan: 5, photo: picture), vent(tapped: true, createdAfterScan: 9)]
        annotations.photos = [photo(picture, path: "photos/001.jpg")]

        let renewal = ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt)

        XCTAssertEqual(renewal.vents.count, 2)
        XCTAssertEqual(renewal.photos.map(\.id), [picture])
        XCTAssertTrue(renewal.remaining.hvac.isEmpty)
        XCTAssertTrue(renewal.remaining.photos.isEmpty)
        XCTAssertTrue(ScanRules.canRescanInPlace(annotations: renewal.remaining))
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: annotations), "the old rule alone sends it to Scan as New Room")
    }

    func testAVentPlacedByHandStillSendsTheRoomToScanAsNewRoom() {
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [vent(tapped: true, createdAfterScan: 5), vent(tapped: nil, createdAfterScan: 20, placement: .lidarRaycast)]
        let renewal = ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt)
        XCTAssertEqual(renewal.vents.count, 1)
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: renewal.remaining))
    }

    func testAVentSavedFromTheListIsNotRenewed() {
        // The Vent button of a row, on the scan-finished screen or in Review in 3D: not tapped during the scan.
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [vent(tapped: nil, createdAfterScan: 30)]
        let renewal = ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt)
        XCTAssertTrue(renewal.vents.isEmpty)
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: renewal.remaining))
    }

    func testAVentTappedInAnEarlierScanIsNotRenewed() {
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [vent(tapped: true, createdAfterScan: -600)]
        XCTAssertTrue(ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt).vents.isEmpty)
        XCTAssertTrue(ScanRules.rescanRenewal(of: annotations, scanCompletedAt: nil).vents.isEmpty, "a room without a finished scan renews nothing")
    }

    func testASamplerStillSendsTheRoomToScanAsNewRoom() throws {
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [vent(tapped: true, createdAfterScan: 5)]
        annotations.samplers = [try PersistenceFixtures.sampler("AE-104", at: SIMD3(0, 1, 0))]
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt).remaining))
    }

    // MARK: - Review of task 91, finding 4: only untouched vents are renewed

    func testATappedVentMovedByHandIsNotRenewed() {
        var moved = vent(tapped: true, createdAfterScan: 5)
        moved.provenance.placementMethod = .lidarRaycast
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [moved]
        let renewal = ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt)
        XCTAssertTrue(renewal.vents.isEmpty)
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: renewal.remaining))
        moved.provenance.placementMethod = .manualEntry
        annotations.hvac = [moved]
        XCTAssertTrue(ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt).vents.isEmpty)
    }

    func testATappedVentWithAMeasurementOrANoteIsNotRenewed() {
        var withFlow = vent(tapped: true, createdAfterScan: 5)
        withFlow.measuredFlowCFM = 120
        var withVelocity = vent(tapped: true, createdAfterScan: 6)
        withVelocity.measuredVelocityMetersPerSecond = 1.4
        var withTemperature = vent(tapped: true, createdAfterScan: 7)
        withTemperature.temperatureCelsius = 18
        var withPressure = vent(tapped: true, createdAfterScan: 8)
        withPressure.pressurePascals = 4
        var withNote = vent(tapped: true, createdAfterScan: 9)
        withNote.notes = "Behind the bookcase"
        for worked in [withFlow, withVelocity, withTemperature, withPressure, withNote] {
            var annotations = RoomAnnotations(roomID: roomID)
            annotations.hvac = [worked]
            XCTAssertTrue(ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt).vents.isEmpty)
        }
        var blankNote = vent(tapped: true, createdAfterScan: 10)
        blankNote.notes = "  "
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [blankNote]
        XCTAssertEqual(ScanRules.rescanRenewal(of: annotations, scanCompletedAt: scannedAt).vents.count, 1, "a blank note is no note")
    }

    // MARK: - Review of task 91, finding 7: Bring Back of a candidate the vent model never saw

    func testACandidateBroughtBackIsOfferedWhateverTheVentModelSaw() {
        let rectangleOnly = HVACCandidate(
            id: UUID(), center: CodableVector3(SIMD3(0, 2.2, 0)), normal: CodableVector3(SIMD3(0, -1, 0)), widthMeters: 0.3,
            heightMeters: 0.2, observationCount: 7, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005,
            meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable
        )
        XCTAssertTrue(HVACCandidateOffer.offered([rectangleOnly], marked: []).isEmpty)
        XCTAssertEqual(HVACCandidateOffer.offered([rectangleOnly], marked: [], broughtBack: [rectangleOnly.id]).map(\.id), [rectangleOnly.id])
    }

    // MARK: - What the person is told

    func testTheGuidanceSaysTheTappedVentsAreRenewed() {
        XCTAssertEqual(ScanRules.guidanceNote(replacesExistingScan: false, ventsRenewed: 0), nil)
        XCTAssertEqual(ScanRules.guidanceNote(replacesExistingScan: true, ventsRenewed: 0), ScanRules.replacesScanNote)
        XCTAssertEqual(
            ScanRules.guidanceNote(replacesExistingScan: true, ventsRenewed: 2),
            ScanRules.replacesScanNote + "\n\n" + "Tap the vents again when the new scan outlines them: the 2 vents you tapped are renewed with the scan (cancel it and they come back)."
        )
        XCTAssertEqual(
            ScanRules.ventsRenewedNote(count: 1),
            "Tap the vent again when the new scan outlines it: the vent you tapped is renewed with the scan (cancel it and it comes back)."
        )
    }

    func testTheScanFinishedScreenSaysTheVentsWereRenewed() {
        XCTAssertNil(ScanRules.ventsRenewedLine(count: 0))
        XCTAssertEqual(ScanRules.ventsRenewedLine(count: 2), "The 2 vents you tapped in the earlier scan were renewed with this one, so only what you tapped this time is saved.")
        XCTAssertEqual(ScanRules.ventsRenewedLine(count: 1), "The vent you tapped in the earlier scan was renewed with this one, so only what you tapped this time is saved.")
    }

    func testTheTextsAreAppMessagesWithAKind() {
        XCTAssertEqual(AppMessage.scanVentsRenewed.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.scanVentsWereRenewed.kind, .information)
        XCTAssertTrue(AppMessage.scanVentsRenewed.texts.contains(ScanRules.ventsRenewedNote(count: 2)))
        XCTAssertTrue(AppMessage.scanVentsWereRenewed.texts.contains(ScanRules.ventsRenewedLine(count: 2) ?? "missing"))
        for text in AppMessage.scanVentsRenewed.texts + AppMessage.scanVentsWereRenewed.texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("\u{2013}"), text)
        }
    }

    // MARK: - Audit H1, way 3: an empty result

    func testAResultWithNoWallsAndNoFloorFoundNoRoom() throws {
        XCTAssertTrue(ScanRules.foundNoRoom(RoomGeometry(source: .roomPlan, capturedAt: scannedAt)))
        XCTAssertFalse(ScanRules.foundNoRoom(try PersistenceFixtures.geometry()))
    }
}
