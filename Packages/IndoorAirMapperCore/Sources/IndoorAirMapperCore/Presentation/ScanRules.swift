import Foundation

/// Rules of the scan flow that need no camera (spec §84: views contain no domain logic).
public enum ScanRules {
    /// "Finish Room" stays disabled this long. Every scan whose room model did not line up with
    /// the camera view on the test device was a capture of about 8 seconds.
    public static let minimumCaptureSeconds: TimeInterval = 12

    static let rescanSuffix = " (rescan)"

    /// A new scan gives the room a new coordinate frame. Everything the user placed in the old
    /// frame would no longer line up, so a room with annotations is never scanned again in place.
    /// Rejected HVAC candidates do not count: they are notes to the detector, not placed by the user.
    /// Build 78: so does the place of a CO2 sensor, which is a position in that frame too.
    public static func canRescanInPlace(annotations: RoomAnnotations, co2Sessions: [CO2Session] = []) -> Bool {
        !co2Sessions.contains { $0.placement.isPlaced }
            && annotations.samplers.isEmpty
            && annotations.hvac.isEmpty
            && annotations.measurements.isEmpty
            && annotations.referencePoints.isEmpty
            && annotations.photos.isEmpty
    }

    /// Audit SCAN-5: what the scan-finished screen offers about the iPad's place. Only a check that gave up
    /// (`hasGivenUpOnFrame`) ends placing with the camera; a frame that is only finding its place again (restoring,
    /// lost for a moment) still offers Check Position. Before, a snapshot of "Try Again is offered" was read, which is
    /// false while the frame is restoring.
    public struct CompletionPosition: Equatable, Sendable {
        public var offersCheckPosition: Bool
        public var placingIsOver: Bool
    }

    /// `holdsRoom`: the session still holds this room (`activeRoomID`). When it doesn't, Check Position could only
    /// answer that the session ended, so placing is over (review of task 95, Low 3).
    public static func completionPosition(frameHeld: Bool, hasGivenUp: Bool, holdsRoom: Bool) -> CompletionPosition {
        let offers = frameHeld || (holdsRoom && !hasGivenUp)
        return CompletionPosition(offersCheckPosition: offers, placingIsOver: !offers)
    }

    /// What a new scan in place renews (task 91, audit C2): the vents tapped during the scan being replaced, with their
    /// pictures. Since build 96 a tapped vent is saved the moment the scan-finished screen loads, in the coordinates of
    /// that scan. Eli: "redo vents but make sure the user knows that they've been renewed". Ask `canRescanInPlace` of
    /// `remaining`: a vent placed by hand, one saved from a list (the Vent button, Review in 3D), one tapped in an
    /// earlier scan, or anything else placed still sends the room to Scan as New Room.
    public struct RescanRenewal: Equatable, Sendable {
        public var vents: [HVACAnnotation]
        public var photos: [PhotoAnnotation]
        /// The annotations without them.
        public var remaining: RoomAnnotations
    }

    /// A vent counts as tapped during the scan being replaced when it was saved from an outline tapped during a scan
    /// (`markedDuringScan`) at or after the moment that scan was saved. Review finding 4: and only while nobody worked
    /// on it since: still where the scan put it (`placementMethod` `visionProjection`; a move by hand or a typed
    /// position changes it), no note, and no measured velocity, flow, temperature or pressure. A vent someone worked on
    /// is real data, so it sends the room to Scan as New Room like anything else placed.
    public static func rescanRenewal(of annotations: RoomAnnotations, scanCompletedAt: Date?) -> RescanRenewal {
        guard let scanCompletedAt else { return RescanRenewal(vents: [], photos: [], remaining: annotations) }
        let vents = annotations.hvac.filter { vent in
            vent.provenance.markedDuringScan == true && vent.createdAt >= scanCompletedAt
                && vent.provenance.placementMethod == .visionProjection
                && (vent.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && vent.measuredVelocityMetersPerSecond == nil && vent.measuredFlowCFM == nil
                && vent.temperatureCelsius == nil && vent.pressurePascals == nil
        }
        let ventIDs = Set(vents.map(\.id))
        let photoIDs = Set(vents.compactMap(\.referencePhotoID))
        var remaining = annotations
        remaining.hvac.removeAll { ventIDs.contains($0.id) }
        remaining.photos.removeAll { photoIDs.contains($0.id) }
        return RescanRenewal(vents: vents, photos: annotations.photos.filter { photoIDs.contains($0.id) }, remaining: remaining)
    }

    /// Task 91 (audit H1): RoomPlan hands over an empty room, without an error, when it saw too little. Such a result is
    /// a capture that saved nothing: the scan before comes back.
    public static func foundNoRoom(_ geometry: RoomGeometry) -> Bool {
        !geometry.surfaces.contains { $0.kind == .wall || $0.kind == .floor }
    }

    /// Name of the room that is created instead of scanning an annotated room again:
    /// "Room 214 (rescan)", then "Room 214 (rescan 2)", and so on. A name that already ends in a
    /// rescan suffix continues its own series instead of getting a second suffix, and a name
    /// that another room of the project already has is skipped.
    public static func rescanRoomName(for name: String, existingNames: [String] = []) -> String {
        let base = baseName(of: name.trimmingCharacters(in: .whitespacesAndNewlines))
        let taken = Set(existingNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var number = max(rescanNumber(of: name) ?? 0, 0) + 1
        while true {
            let candidate = number == 1 ? base + rescanSuffix : "\(base) (rescan \(number))"
            if !taken.contains(candidate.lowercased()) {
                return candidate
            }
            number += 1
        }
    }

    /// 1 for "X (rescan)", 2 for "X (rescan 2)", nil for a name without a rescan suffix.
    private static func rescanNumber(of name: String) -> Int? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(")"), let open = trimmed.range(of: " (rescan", options: .backwards) else { return nil }
        let inside = trimmed[open.upperBound...].dropLast().trimmingCharacters(in: .whitespaces)
        if inside.isEmpty {
            return 1
        }
        guard let number = Int(inside), number >= 2 else { return nil }
        return number
    }

    static func baseName(of name: String) -> String {
        guard rescanNumber(of: name) != nil, let open = name.range(of: " (rescan", options: .backwards) else { return name }
        return String(name[..<open.lowerBound])
    }

    // MARK: - A new scan of a room

    /// Clear the completed status before deleting any part of the previous scan. Remove geometry
    /// first because the room screen also recognizes a scan by the presence of a room model.
    public static func removePreviousScan(
        store: any ProjectStoring, projectID: UUID, roomID: UUID, at date: Date
    ) async throws -> RoomRecordUpdate {
        let update = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            if let reset = roomRecordForNewScan(room, at: date) { room = reset }
        }
        try await store.deleteGeometry(projectID: projectID, roomID: roomID)
        for kind in previousScanArtifacts {
            try await store.deleteArtifact(kind, projectID: projectID, roomID: roomID)
        }
        try await store.deleteCandidateThumbnails(projectID: projectID, roomID: roomID, keeping: [])
        return update
    }

    /// Everything a scan produces in its coordinate frame, apart from the geometry and thumbnails.
    private static let previousScanArtifacts: [RoomArtifact] = [
        .capturedRoom, .capturedRoomData, .usdz, .scanAlignment, .hvacCandidates, .worldMap, .worldMapRecord
    ]

    /// The room record at the moment a new capture has really started. The record says "not
    /// scanned" until the new scan is saved. What the user entered stays. Nil when already reset.
    public static func roomRecordForNewScan(_ room: RoomRecord, at date: Date) -> RoomRecord? {
        guard room.scanStatus != .notScanned || room.geometrySource != nil || room.scanCompletedAt != nil else {
            return nil
        }
        var reset = room
        reset.scanStatus = .notScanned
        reset.geometrySource = nil
        reset.scanCompletedAt = nil
        reset.updatedAt = date
        return reset
    }

    /// The new result and its location belong to the same scan. A scan without a fix clears
    /// coordinates carried by a previous result.
    public static func completeScan(
        store: any ProjectStoring, projectID: UUID, roomID: UUID,
        geometry: RoomGeometry, location: RoomLocation?, at date: Date
    ) async throws -> RoomRecordUpdate {
        let source = geometry.source
        let observedDoorState = geometry.agreedDoorState
        // Audit GEOM-3: a door answer an earlier scan filled in (the log's current room-wide entry came from a scan)
        // follows the newest scan; an answer a person gave stays. A person who saves the room form with the scan's
        // answer unchanged logs nothing (`roomWideChanges` logs changes only), so that answer still follows the next
        // scan: keeping what the scan said isn't taken as an answer of their own (review of task 95, Low 8).
        let doorAnswerCameFromAScan: Bool
        if let logStore = OpeningStateLogStorage.logStore(for: store),
           let log = try? await logStore.loadOpeningStateLog(projectID: projectID, roomID: roomID) {
            doorAnswerCameFromAScan = log.currentEntry(for: .allDoors)?.source == .scan
        } else {
            doorAnswerCameFromAScan = false
        }
        return try await store.updateRoom(projectID: projectID, roomID: roomID) { record in
            record.scanStatus = .complete
            record.geometrySource = source
            record.scanCompletedAt = date
            record.updatedAt = date
            record.location = location
            if record.doorState == .unknown || doorAnswerCameFromAScan, let observedDoorState {
                record.doorState = observedDoorState
            }
        }
    }

    // MARK: - Leaving the scan flow

    /// Whether the session must give up the coordinate frame when the user leaves the scan flow
    /// before a scan was saved and accepted.
    ///
    /// A running capture always ends the room on the session. Otherwise the session is only
    /// released when THIS flow produced a scan that the user did not accept ("Scan Again"): its
    /// frame must not be used for placing. A session that holds the room from an earlier,
    /// accepted scan is left alone, so opening the scan flow and cancelling changes nothing.
    public static func releasesSessionWhenLeaving(
        sessionHoldsThisRoom: Bool,
        flowProducedAScanThatWasNotAccepted: Bool,
        captureIsRunning: Bool
    ) -> Bool {
        guard sessionHoldsThisRoom else { return false }
        return captureIsRunning || flowProducedAScanThatWasNotAccepted
    }

    // MARK: - Preparing a room for placing

    public enum PlacementPreparation: Equatable, Sendable {
        /// The session does not hold the frame of this room. The lock belongs to the room the
        /// session holds and must not be changed.
        case leaveLockUntouched
        /// The scan could not be checked when it ended and can be checked now.
        case runCheck
        /// Lock placing with this text, or unlock it when the text is nil.
        case setLock(message: String?)
    }

    /// What to do when a room is opened for placing.
    public static func placementPreparation(
        document: ScanAlignmentDocument?,
        sessionHoldsThisRoom: Bool,
        frameState: WorldFrameState
    ) -> PlacementPreparation {
        guard sessionHoldsThisRoom else { return .leaveLockUntouched }
        if let document, document.needsCheck, frameState == .held {
            return .runCheck
        }
        return .setLock(message: placementBlockMessage(for: document))
    }

    /// Whether what `prepareForPlacement` found out may still be written and applied after it
    /// waited. It may not when the session holds another room by now, and not when a new capture
    /// has begun in the meantime (also of the same room): the result belongs to the scan before.
    public static func mayApplyPreparedResult(sessionHoldsThisRoom: Bool, scanGenerationAtStart: Int, scanGenerationNow: Int) -> Bool {
        sessionHoldsThisRoom && scanGenerationAtStart == scanGenerationNow
    }

    /// What the check after the scan is made from (task 91).
    public enum CheckOfTheScanSamples: Equatable, Sendable {
        /// The samples of the capture and those of the moment after processing, as always.
        case captureAndNow
        /// The place was held all through the capture and lost only after Finish (the camera stalled during
        /// processing, for example). The samples of the capture were taken in the frame of the capture, with the
        /// room model of the same session, so they are the evidence the check needs. What the camera sees now is
        /// left out: it may be in another frame.
        case captureOnly
        /// The place was not held through the capture either: the check waits until the position is confirmed.
        case notChecked
    }

    /// Before task 91 a scan whose place was lost only after Finish threw away every sample of its capture
    /// ("The scan couldn't be checked: the iPad lost its place in the room at the end.").
    public static func samplesForTheCheckOfTheScan(frameKeptAfterProcessing: Bool, frameHeldThroughTheCapture: Bool) -> CheckOfTheScanSamples {
        if frameKeptAfterProcessing { return .captureAndNow }
        return frameHeldThroughTheCapture ? .captureOnly : .notChecked
    }

    /// The check of a scan that runs later (`prepareForPlacement`) samples for this long, at the pace of a position
    /// check, in place of one camera frame (task 91): one frame sees one wall direction, or calls a cluttered
    /// corner serious from a single look.
    public static let delayedCheckSeconds: TimeInterval = 3

    /// The document after a check that ran later than the scan. A check that still could not
    /// decide changes nothing: it stays due, and what the user already chose stays.
    public static func documentAfterDelayedCheck(
        previous: ScanAlignmentDocument,
        result: ScanAlignmentResult,
        at date: Date
    ) -> ScanAlignmentDocument {
        guard result.verdict != .insufficientData else { return previous }
        return ScanAlignmentDocument(roomID: previous.roomID, checkedAt: date, result: result)
    }

    // MARK: - Placing after a scan

    // Every text below says in its first sentence what to do. What happened comes after it.

    public static let alignmentSuspectMessage = "Scan the room again, slowly, for at least 15 seconds. "
        + "The room model may not line up with what the camera sees, so anything placed now could land in the wrong spot. "
        + "If a new scan is cancelled or fails, this one comes back."

    /// The first button is "Continue" for a scan that could not be checked.
    private static let continueFirst = "Continue, then check the positions in Review in 3D. "
    private static let scanAgainOrContinue = "Scan again, or continue and check the positions in Review in 3D. "

    /// Why the check could not be made, and what to do. Each reason has its own sentence, so
    /// the text never claims something that did not happen.
    public static func alignmentUncheckedMessage(reason: ScanAlignmentNotCheckedReason?) -> String {
        switch reason {
        case nil:
            return continueFirst + "The scan couldn't be checked: the iPad saw too few walls. "
                + "For a check, scan again and point it at the walls."
        case .frameNotHeld:
            return scanAgainOrContinue
                + "The scan couldn't be checked: the iPad lost its place in the room at the end."
        case .simulatedCapture:
            return "Nothing to do here: this capture was simulated, so there was nothing to check."
        }
    }

    /// What the user is told about the result of the alignment check, nil when it is aligned.
    public static func alignmentMessage(for result: ScanAlignmentResult) -> String? {
        switch result.verdict {
        case .aligned:
            return nil
        case .suspect:
            guard result.reason == .floorHeightDoesNotMatch else { return alignmentSuspectMessage }
            let apart = result.floorOffsetMeters.map {
                " (" + String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), $0) + " m apart)"
            } ?? ""
            return "Scan the room again and point the iPad at the floor for a moment. "
                + "The room model's floor isn't where the camera finds the floor\(apart), "
                + "so anything placed now could end up at the wrong height."
        case .insufficientData:
            switch result.reason {
            case .tooFewFloorSamples, .noFloorInModel:
                return continueFirst
                    + "The floor height couldn't be checked: the iPad saw too little of the floor. "
                    + "For a check, scan again and point it at the floor too."
            case .tooFewWallDirections:
                return continueFirst + "The scan couldn't be checked: the iPad only saw walls on one side. "
                    + "For a check, scan again and point it at walls on different sides of the room."
            case .noDepthData:
                return scanAgainOrContinue
                    + "The scan couldn't be checked: the iPad's depth sensor gave no data."
            case .tooFewWallSamples, .wallsDoNotMatch, .floorHeightDoesNotMatch, .floorHeightChanged, nil:
                return alignmentUncheckedMessage(reason: nil)
            }
        }
    }

    /// Shown on the room screen for a scan whose stored result would not pass the rule of today.
    public static let olderCheckNote = "This scan was checked by an older version of the app, "
        + "so check the position before placing anything."

    /// Shown on the room screen for a scan that was called aligned and whose own numbers speak
    /// against that by the rule of today.
    public static let failsTodaysCheckNote = "This scan's room model may not line up with the positions, "
        + "so take a look at them in Review in 3D."

    /// What the room screen says about a scan that was called aligned by a rule that is no
    /// longer trusted, nil when there is nothing to say. Shown whether or not the AR session
    /// holds the room.
    public static func olderScanNote(for document: ScanAlignmentDocument?, positionWasConfirmedInThisSession: Bool) -> String? {
        guard needsPositionCheckBeforePlacing(document, positionWasConfirmedInThisSession: positionWasConfirmedInThisSession),
              let document else {
            return nil
        }
        return ScanAlignmentCheck.verdictToday(of: document.result) == .suspect ? failsTodaysCheckNote : olderCheckNote
    }

    /// Whether placing in AR asks for "Check Position" first, because the scan was called
    /// aligned by a rule that is no longer trusted. Once the position was confirmed against
    /// the real room in this session, nothing more is asked. The stored file is not changed.
    public static func needsPositionCheckBeforePlacing(_ document: ScanAlignmentDocument?, positionWasConfirmedInThisSession: Bool) -> Bool {
        guard let document, !positionWasConfirmedInThisSession, document.result.verdict == .aligned else { return false }
        return !ScanAlignmentCheck.passesTodaysRule(document.result)
    }

    /// Shown instead of the scan when the room already has annotations.
    public static let rescanBlockedMessage = "This room already has samplers or vents placed, and they wouldn't line up with a new scan. "
        + "Scan it as a new room instead."

    /// Shown while a capture runs and while its result is saved and checked.
    public static let placingOpensAfterScanMessage = "Placing opens once the scan is finished and checked."

    /// Shown before a scan of a room that already has one.
    public static let replacesScanNote = "This room already has a scan, and the new one takes its place once it's "
        + "saved (cancel the new scan and the earlier one comes back)."

    /// Task 91: the note before a scan: that it takes the place of the room's scan, and that the vents tapped in that
    /// scan are renewed with it.
    public static func guidanceNote(replacesExistingScan: Bool, ventsRenewed: Int) -> String? {
        guard replacesExistingScan else { return nil }
        guard ventsRenewed > 0 else { return replacesScanNote }
        return replacesScanNote + "\n\n" + ventsRenewedNote(count: ventsRenewed)
    }

    /// Task 91 (audit C2): said before the new scan, when it renews vents that were tapped in the scan it replaces.
    public static func ventsRenewedNote(count: Int) -> String {
        count == 1
            ? "Tap the vent again when the new scan outlines it: the vent you tapped is renewed with the scan (cancel it and it comes back)."
            : "Tap the vents again when the new scan outlines them: the \(count) vents you tapped are renewed with the scan (cancel it and they come back)."
    }

    /// Task 91 (audit C2): on the scan-finished screen of the new scan. Nil when nothing was renewed.
    public static func ventsRenewedLine(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1
            ? "The vent you tapped in the earlier scan was renewed with this one, so only what you tapped this time is saved."
            : "The \(count) vents you tapped in the earlier scan were renewed with this one, so only what you tapped this time is saved."
    }

    /// Task b119: under the message of a new scan that failed or was cancelled, when the room got its scan back.
    public static let earlierScanKeptNote = "Your earlier scan of this room is kept."

    public static let alignmentMissingMessage = "Scan the room again: "
        + "the result of this scan's check is missing, so nothing can be placed in the room yet."

    public static let choiceNotSavedMessage = "Free up some storage on the iPad and try again. "
        + "Your choice couldn't be saved, so nothing can be placed yet."

    /// Why nothing may be placed in a scanned room, nil when placing is allowed.
    /// Placing needs verdict aligned, or insufficientData that the user acknowledged, or suspect
    /// that the user overrode. A room without the document never allows placing.
    public static func placementBlockMessage(for document: ScanAlignmentDocument?) -> String? {
        guard let document else { return alignmentMissingMessage }
        guard !document.allowsPlacement else { return nil }
        if let notChecked = document.notChecked {
            return alignmentUncheckedMessage(reason: notChecked)
        }
        return alignmentMessage(for: document.result) ?? alignmentUncheckedMessage(reason: nil)
    }

    /// The same after the user chose "Continue Anyway" or "Continue". The choice only counts
    /// once it is in the file: a choice that could not be saved would be gone after a restart,
    /// and an export would not show it.
    public static func placementBlockMessage(afterChoosing document: ScanAlignmentDocument, wasSaved: Bool) -> String? {
        if let message = placementBlockMessage(for: document) {
            return message
        }
        return wasSaved ? nil : choiceNotSavedMessage
    }

    /// Audit STORE-2: Export Project goes without the model since task 92, so the line says what's left out.
    public static let modelFileMissingNote = "Scan the room again as a new room if you need its 3D model file: "
        + "this room has none, and Export leaves it out until then."

    /// True for a room that was scanned with RoomPlan but has no room.usdz, for example because
    /// the app was closed while the file was being written.
    public static func isModelFileMissing(geometrySource: GeometrySource?, hasModelFile: Bool, storeKeepsFiles: Bool) -> Bool {
        storeKeepsFiles && geometrySource == .roomPlan && !hasModelFile
    }

    /// Whole seconds left until "Finish Room" is enabled, rounded up. A time that is not a real
    /// duration counts as no time elapsed.
    public static func secondsUntilFinishIsAllowed(elapsedSeconds: TimeInterval) -> Int {
        let elapsed = elapsedSeconds.isFinite ? max(elapsedSeconds, 0) : 0
        return Int(max(minimumCaptureSeconds - elapsed, 0).rounded(.up))
    }

    public static func isFinishAllowed(elapsedSeconds: TimeInterval) -> Bool {
        secondsUntilFinishIsAllowed(elapsedSeconds: elapsedSeconds) == 0
    }

    /// "Keep scanning: 8 s" while finishing is not allowed yet, nil afterwards.
    public static func finishHint(elapsedSeconds: TimeInterval) -> String? {
        let remaining = secondsUntilFinishIsAllowed(elapsedSeconds: elapsedSeconds)
        return remaining > 0 ? "Keep scanning: \(remaining) s" : nil
    }
}
