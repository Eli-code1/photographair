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
        XCTAssertEqual(ScanRules.placementBlockMessage(for: document(.insufficientData)), ScanRules.alignmentUncheckedMessage(reason: nil))
        XCTAssertNil(ScanRules.placementBlockMessage(for: document(.insufficientData, acknowledgedUnchecked: true)))
    }

    func testAnOverrideDoesNotUnlockAnUncheckedScan() {
        XCTAssertNotNil(ScanRules.placementBlockMessage(for: document(.insufficientData, userOverride: true)))
    }

    func testAScanWhoseFrameWasNotHeldBlocksLikeAnyUncheckedScan() {
        let unchecked = ScanAlignmentDocument.notChecked(roomID: UUID(), at: now, reason: .frameNotHeld)
        XCTAssertEqual(ScanRules.placementBlockMessage(for: unchecked), ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld))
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
            // Changed with task 38, here and below: what to do comes first.
            "Scan the room again, slowly, for at least 15 seconds. "
                + "The room model may not line up with what the camera sees, so anything placed now could land in the wrong spot. "
                + "The new scan takes this one's place once it's saved. If a new scan is cancelled or fails, this one comes back. "
                + "A room with things already placed offers Scan as New Room, so what you placed before stays in the old room."
        )
        XCTAssertEqual(
            ScanRules.alignmentUncheckedMessage(reason: nil),
            "Continue, then check the positions in Review in 3D. "
                + "The scan couldn't be checked: the iPad saw too few walls. "
                + "For a check, scan again and point it at the walls."
        )
        XCTAssertEqual(
            ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld),
            "Scan again, or continue and check the positions in Review in 3D. "
                + "The scan couldn't be checked: the iPad lost its place in the room at the end."
        )
        XCTAssertEqual(
            ScanRules.alignmentUncheckedMessage(reason: .simulatedCapture),
            "Nothing to do here: this capture was simulated, so there was nothing to check."
        )
        XCTAssertEqual(ScanRules.placingOpensAfterScanMessage, "Placing opens once the scan is finished and checked.")
        XCTAssertEqual(
            ScanRules.replacesScanNote,
            "This room already has a scan, and the new one takes its place once it's saved "
                + "(cancel the new scan and the earlier one comes back)."
        )
        XCTAssertEqual(
            ScanRules.choiceNotSavedMessage,
            "Free up some storage on the iPad and try again. Your choice couldn't be saved, so nothing can be placed yet."
        )
    }

    func testNoReasonClaimsSomethingThatIsNotTrueForIt() {
        XCTAssertFalse(ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld).contains("too few walls"))
        XCTAssertFalse(ScanRules.alignmentUncheckedMessage(reason: .simulatedCapture).contains("too few walls"))
    }

    // MARK: - Leaving the scan flow

    func testLeavingBeforeAnythingWasScannedKeepsTheSessionOfTheRoom() {
        // The room was scanned earlier and the session still holds its frame. Opening the scan
        // flow and cancelling must leave it as it was, so annotation can go on.
        XCTAssertFalse(ScanRules.releasesSessionWhenLeaving(
            sessionHoldsThisRoom: true, flowProducedAScanThatWasNotAccepted: false, captureIsRunning: false
        ))
    }

    func testLeavingAfterScanAgainReleasesTheSession() {
        XCTAssertTrue(ScanRules.releasesSessionWhenLeaving(
            sessionHoldsThisRoom: true, flowProducedAScanThatWasNotAccepted: true, captureIsRunning: false
        ))
    }

    func testLeavingARunningCaptureReleasesTheSession() {
        XCTAssertTrue(ScanRules.releasesSessionWhenLeaving(
            sessionHoldsThisRoom: true, flowProducedAScanThatWasNotAccepted: false, captureIsRunning: true
        ))
    }

    func testASessionOfAnotherRoomIsNeverReleased() {
        for unaccepted in [true, false] {
            XCTAssertFalse(ScanRules.releasesSessionWhenLeaving(
                sessionHoldsThisRoom: false, flowProducedAScanThatWasNotAccepted: unaccepted, captureIsRunning: false
            ))
        }
    }

    // MARK: - Preparing a room for placing

    private let held = WorldFrameState.held

    func testARoomThatTheSessionDoesNotHoldLeavesTheLockAlone() {
        for stored in [nil, document(.aligned), document(.suspect), ScanAlignmentDocument.notChecked(roomID: UUID(), at: now, reason: .frameNotHeld)] {
            XCTAssertEqual(
                ScanRules.placementPreparation(document: stored, sessionHoldsThisRoom: false, frameState: held),
                .leaveLockUntouched
            )
        }
    }

    func testARoomWithoutADocumentIsLocked() {
        XCTAssertEqual(
            ScanRules.placementPreparation(document: nil, sessionHoldsThisRoom: true, frameState: held),
            .setLock(message: ScanRules.alignmentMissingMessage)
        )
    }

    func testAnAlignedRoomIsUnlocked() {
        XCTAssertEqual(
            ScanRules.placementPreparation(document: document(.aligned), sessionHoldsThisRoom: true, frameState: held),
            .setLock(message: nil)
        )
    }

    func testAScanThatWasNotCheckedIsCheckedOnceTheFrameIsHeld() {
        let pending = ScanAlignmentDocument.notChecked(roomID: UUID(), at: now, reason: .frameNotHeld)
        XCTAssertEqual(ScanRules.placementPreparation(document: pending, sessionHoldsThisRoom: true, frameState: held), .runCheck)
        for state in [WorldFrameState.restoring, .lost, .notEstablished] {
            XCTAssertEqual(
                ScanRules.placementPreparation(document: pending, sessionHoldsThisRoom: true, frameState: state),
                .setLock(message: ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld)),
                "\(state)"
            )
        }
    }

    func testASimulatedCaptureIsNeverCheckedLater() {
        let simulated = ScanAlignmentDocument.notChecked(roomID: UUID(), at: now, reason: .simulatedCapture)
        XCTAssertEqual(
            ScanRules.placementPreparation(document: simulated, sessionHoldsThisRoom: true, frameState: held),
            .setLock(message: ScanRules.alignmentUncheckedMessage(reason: .simulatedCapture))
        )
    }

    func testAPreparedResultIsOnlyUsedForTheScanItWasPreparedFor() {
        XCTAssertTrue(ScanRules.mayApplyPreparedResult(sessionHoldsThisRoom: true, scanGenerationAtStart: 3, scanGenerationNow: 3))
        // A new capture of the same room began while the preparation was waiting.
        XCTAssertFalse(ScanRules.mayApplyPreparedResult(sessionHoldsThisRoom: true, scanGenerationAtStart: 3, scanGenerationNow: 4))
        // The session moved on to another room.
        XCTAssertFalse(ScanRules.mayApplyPreparedResult(sessionHoldsThisRoom: false, scanGenerationAtStart: 3, scanGenerationNow: 3))
        XCTAssertFalse(ScanRules.mayApplyPreparedResult(sessionHoldsThisRoom: false, scanGenerationAtStart: 3, scanGenerationNow: 4))
    }

    func testTheDelayedCheckReplacesTheDocumentWhenItCouldDecide() {
        let roomID = UUID()
        let pending = ScanAlignmentDocument.notChecked(roomID: roomID, at: now, reason: .frameNotHeld)
        let later = now.addingTimeInterval(300)
        for verdict in [ScanAlignmentVerdict.aligned, .suspect] {
            let result = ScanAlignmentResult(sampleCount: 12, agreeingCount: 9, ignoredSampleCount: 30, medianDistanceMeters: 0.03, verdict: verdict)
            let checked = ScanRules.documentAfterDelayedCheck(previous: pending, result: result, at: later)
            XCTAssertEqual(checked.roomID, roomID)
            XCTAssertEqual(checked.checkedAt, later)
            XCTAssertEqual(checked.result, result)
            XCTAssertNil(checked.notChecked)
            XCTAssertFalse(checked.needsCheck)
            XCTAssertFalse(checked.userOverride)
            XCTAssertEqual(checked.allowsPlacement, verdict == .aligned)
        }
    }

    func testADelayedCheckThatSawTooFewWallsStaysDue() {
        var pending = ScanAlignmentDocument.notChecked(roomID: UUID(), at: now, reason: .frameNotHeld)
        pending.acknowledgedUnchecked = true
        let result = ScanAlignmentResult(sampleCount: 2, agreeingCount: 2, ignoredSampleCount: 40, medianDistanceMeters: 0.01, verdict: .insufficientData)

        let after = ScanRules.documentAfterDelayedCheck(previous: pending, result: result, at: now.addingTimeInterval(300))

        // Nothing was learned, so nothing changes: the check runs again next time, and what
        // the user already chose stays.
        XCTAssertEqual(after, pending)
        XCTAssertTrue(after.needsCheck)
    }

    func testTheWholeDelayedCheckSequence() {
        let roomID = UUID()
        // 1. The scan ended with the frame not held.
        let pending = ScanAlignmentDocument.notChecked(roomID: roomID, at: now, reason: .frameNotHeld)
        XCTAssertNotNil(ScanRules.placementBlockMessage(for: pending))
        // 2. The room is opened, the frame is still being restored: locked, no check.
        XCTAssertEqual(
            ScanRules.placementPreparation(document: pending, sessionHoldsThisRoom: true, frameState: .restoring),
            .setLock(message: ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld))
        )
        // 3. The frame is held: the check runs.
        XCTAssertEqual(ScanRules.placementPreparation(document: pending, sessionHoldsThisRoom: true, frameState: held), .runCheck)
        let result = ScanAlignmentResult(sampleCount: 20, agreeingCount: 14, ignoredSampleCount: 29, medianDistanceMeters: 0.02, verdict: .aligned)
        let checked = ScanRules.documentAfterDelayedCheck(previous: pending, result: result, at: now.addingTimeInterval(60))
        // 4. With the new document placing is open, and the check is not due again.
        XCTAssertEqual(ScanRules.placementPreparation(document: checked, sessionHoldsThisRoom: true, frameState: held), .setLock(message: nil))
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

    func testRescanClearsCompletedStatusBeforeRemovingAnyScanFiles() async throws {
        let backing = InMemoryProjectStore()
        let store = FailingProjectStore(wrapping: backing)
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let capturedAt = now
        _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            room.scanStatus = .complete
            room.geometrySource = .fixture
            room.scanCompletedAt = capturedAt
        }
        let geometry = try PersistenceFixtures.geometry()
        try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
        try await store.saveArtifact(Data([1]), kind: .capturedRoom, projectID: projectID, roomID: roomID)
        try await store.saveArtifact(Data([2]), kind: .capturedRoomData, projectID: projectID, roomID: roomID)
        let replacementAt = now.addingTimeInterval(60)

        await store.setAnotherWriter { _ in
            throw PersistenceError.writeFailed(file: "room.json", reason: "simulated failure")
        }
        do {
            _ = try await ScanRules.removePreviousScan(store: store, projectID: projectID, roomID: roomID, at: replacementAt)
            XCTFail("expected the room record write to fail")
        } catch is PersistenceError {}
        let originalRecord = try await store.loadRoom(projectID: projectID, roomID: roomID)
        let originalGeometry = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        let originalCapture = await backing.artifactData(.capturedRoom, projectID: projectID, roomID: roomID)
        XCTAssertEqual(originalRecord.scanStatus, .complete)
        XCTAssertEqual(originalGeometry, geometry)
        XCTAssertEqual(originalCapture, Data([1]))

        await store.setArtifactThatFailsDeletion(.capturedRoomData)
        do {
            _ = try await ScanRules.removePreviousScan(store: store, projectID: projectID, roomID: roomID, at: replacementAt)
            XCTFail("expected artifact removal to fail")
        } catch is PersistenceError {}
        let interruptedRecord = try await store.loadRoom(projectID: projectID, roomID: roomID)
        let interruptedGeometry = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        let interruptedCapture = await backing.artifactData(.capturedRoom, projectID: projectID, roomID: roomID)
        XCTAssertEqual(interruptedRecord.scanStatus, .notScanned)
        XCTAssertNil(interruptedRecord.scanCompletedAt)
        XCTAssertNil(interruptedGeometry)
        XCTAssertNil(interruptedCapture)

        await store.setArtifactThatFailsDeletion(nil)
        _ = try await ScanRules.removePreviousScan(store: store, projectID: projectID, roomID: roomID, at: replacementAt)
        let remainingRawCapture = await backing.artifactData(.capturedRoomData, projectID: projectID, roomID: roomID)
        XCTAssertNil(remainingRawCapture)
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
