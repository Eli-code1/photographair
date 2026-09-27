import XCTest
@testable import IndoorAirMapperCore

/// Who may place annotations in a scanned room, depending on the alignment check and on what
/// the user chose.
final class ScanPlacementRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func document(
        _ verdict: ScanAlignmentVerdict,
        userOverride: Bool = false,
        acknowledgedUnchecked: Bool = false,
        notChecked: ScanAlignmentNotCheckedReason? = nil
    ) -> ScanAlignmentDocument {
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 3, ignoredSampleCount: 0, medianDistanceMeters: 1, verdict: verdict)
        return ScanAlignmentDocument(
            roomID: UUID(),
            checkedAt: now,
            result: result,
            userOverride: userOverride,
            acknowledgedUnchecked: acknowledgedUnchecked,
            notChecked: notChecked
        )
    }

    func testAnAlignedScanAllowsPlacing() {
        XCTAssertNil(ScanRules.placementBlockMessage(for: document(.aligned)))
        XCTAssertTrue(document(.aligned).allowsPlacement)
    }

    func testASuspectScanBlocksUntilTheUserContinuesAnyway() {
        XCTAssertEqual(ScanRules.placementBlockMessage(for: document(.suspect)), ScanRules.alignmentSuspectMessage)
        XCTAssertNil(ScanRules.placementBlockMessage(for: document(.suspect, userOverride: true)))
    }

    func testAcknowledgingDoesNotUnlockASuspectScan() {
        XCTAssertNotNil(ScanRules.placementBlockMessage(for: document(.suspect, acknowledgedUnchecked: true)))
    }

    func testAnUncheckedScanBlocksUntilTheUserAcknowledges() {
        XCTAssertEqual(ScanRules.placementBlockMessage(for: document(.insufficientData)), ScanRules.alignmentUncheckedMessage)
        XCTAssertNil(ScanRules.placementBlockMessage(for: document(.insufficientData, acknowledgedUnchecked: true)))
    }

    func testAnOverrideDoesNotUnlockAnUncheckedScan() {
        XCTAssertNotNil(ScanRules.placementBlockMessage(for: document(.insufficientData, userOverride: true)))
    }

    func testAScanWhoseFrameWasNotHeldBlocksLikeAnyUncheckedScan() {
        let unchecked = ScanAlignmentDocument.notChecked(roomID: UUID(), at: now, reason: .frameNotHeld)
        XCTAssertEqual(ScanRules.placementBlockMessage(for: unchecked), ScanRules.alignmentUncheckedMessage)
        XCTAssertFalse(unchecked.allowsPlacement)
    }

    func testARoomWithoutAnAlignmentDocumentNeverAllowsPlacing() {
        XCTAssertEqual(ScanRules.placementBlockMessage(for: nil), ScanRules.alignmentMissingMessage)
    }

    func testAChoiceThatCouldNotBeSavedKeepsPlacingLocked() {
        let chosen = document(.suspect, userOverride: true)
        XCTAssertNil(ScanRules.placementBlockMessage(afterChoosing: chosen, wasSaved: true))
        XCTAssertEqual(ScanRules.placementBlockMessage(afterChoosing: chosen, wasSaved: false), ScanRules.choiceNotSavedMessage)

        let acknowledged = document(.insufficientData, acknowledgedUnchecked: true)
        XCTAssertNil(ScanRules.placementBlockMessage(afterChoosing: acknowledged, wasSaved: true))
        XCTAssertEqual(ScanRules.placementBlockMessage(afterChoosing: acknowledged, wasSaved: false), ScanRules.choiceNotSavedMessage)
    }

    func testASavedChoiceThatDoesNotUnlockStaysLocked() {
        XCTAssertEqual(
            ScanRules.placementBlockMessage(afterChoosing: document(.suspect), wasSaved: true),
            ScanRules.alignmentSuspectMessage
        )
    }

    func testMessages() {
        XCTAssertEqual(
            ScanRules.alignmentSuspectMessage,
            "The room model may not line up with the camera view. Annotations placed now could be in the wrong place. "
                + "Scan the room again, moving slowly for at least 15 seconds."
        )
        XCTAssertEqual(
            ScanRules.alignmentUncheckedMessage,
            "The app could not check whether the room model lines up with the camera view, because too few walls were seen. "
                + "Scan again and point the iPad at the walls, or continue and check positions in Review in 3D."
        )
        XCTAssertEqual(
            ScanRules.choiceNotSavedMessage,
            "The choice could not be saved, so placing stays locked. Free up storage space and try again."
        )
    }

    // MARK: - A new scan of a room

    func testANewScanResetsTheRoomRecord() {
        let room = RoomRecord(
            projectID: UUID(),
            name: "Room 214",
            doorState: .open,
            scanStatus: .complete,
            geometrySource: .roomPlan,
            scanCompletedAt: now,
            createdAt: now,
            updatedAt: now
        )
        let later = now.addingTimeInterval(60)

        let reset = ScanRules.roomRecordForNewScan(room, at: later)

        XCTAssertEqual(reset?.scanStatus, .notScanned)
        XCTAssertNil(reset?.geometrySource)
        XCTAssertNil(reset?.scanCompletedAt)
        XCTAssertEqual(reset?.updatedAt, later)
        // What the user entered stays.
        XCTAssertEqual(reset?.name, "Room 214")
        XCTAssertEqual(reset?.doorState, .open)
        XCTAssertEqual(reset?.id, room.id)
    }

    func testARoomThatWasNeverScannedIsNotTouched() {
        let room = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: now, updatedAt: now)
        XCTAssertNil(ScanRules.roomRecordForNewScan(room, at: now.addingTimeInterval(60)))
    }

    // MARK: - Rescan names

    func testRescanNamesDoNotStack() {
        XCTAssertEqual(ScanRules.rescanRoomName(for: "Room 214", existingNames: ["Room 214"]), "Room 214 (rescan)")
        XCTAssertEqual(ScanRules.rescanRoomName(for: "Room 214 (rescan)", existingNames: ["Room 214", "Room 214 (rescan)"]), "Room 214 (rescan 2)")
        XCTAssertEqual(
            ScanRules.rescanRoomName(for: "Room 214 (rescan 2)", existingNames: ["Room 214", "Room 214 (rescan)", "Room 214 (rescan 2)"]),
            "Room 214 (rescan 3)"
        )
    }

    func testRescanNamesSkipNamesThatAreTaken() {
        // The original room is rescanned a second time.
        XCTAssertEqual(ScanRules.rescanRoomName(for: "Room 214", existingNames: ["Room 214", "Room 214 (rescan)"]), "Room 214 (rescan 2)")
        XCTAssertEqual(ScanRules.rescanRoomName(for: "Lab", existingNames: ["lab (RESCAN)", "Lab"]), "Lab (rescan 2)")
    }

    func testRescanNameOfANameThatOnlyLooksNumbered() {
        XCTAssertEqual(ScanRules.rescanRoomName(for: "  Lab  ", existingNames: []), "Lab (rescan)")
        XCTAssertEqual(ScanRules.rescanRoomName(for: "Room (2)", existingNames: []), "Room (2) (rescan)")
    }
}
