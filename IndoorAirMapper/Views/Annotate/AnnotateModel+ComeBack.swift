import Foundation
import IndoorAirMapperCore

/// Task 53: coming back to a room. The session is started from the map saved with the scan,
/// the screen shows the camera and one calm line while ARKit looks for the room
/// (`RoomFinding`), and once it has found it, placing opens through the one call that opens
/// placing after a scan (`openPlacing`): the marker holds the frame, the position check
/// confirms it, the alignment gate decides. Nothing is placed before.
extension AnnotateModel {
    /// True while the screen shows the search for the room instead of the placing screen.
    var isFindingRoom: Bool {
        guard let roomFinding else { return false }
        return roomFinding.phase != .found
    }

    /// The line of the search, nil once the room was found. Task 120 (audit S10): it names the room.
    var roomFindingLine: String? {
        isFindingRoom ? roomFinding?.line(roomName: roomName) : nil
    }

    /// Starts the session from the saved map. Internal for the form harness.
    func startComingBack() async {
        let started = await frameSource.startComingBack(projectID: projectID, roomID: roomID)
        logFrame("come back started=\(started)")
        guard started else { return }
        roomFinding = RoomFinding()
        await markPlacementsOfThisVisit()
    }

    /// "Keep Looking".
    func keepLooking() {
        roomFinding?.keepLooking(atSeconds: lastSearchSeconds)
        logFrame("come back: keep looking")
    }

    /// Called on every refresh. When ARKit has found the room, placing is opened once. Task 120 (audit M3): in any
    /// phase, also after 180 s; the seconds are only those with the app open and the camera running.
    func watchRoomFinding() {
        watchCornerLineUp()
        guard var finding = roomFinding, isFindingRoom,
              let reading = frameSource.roomFindingReading(for: roomID) else { return }
        let before = finding.phase
        // Task 110: while the room is lined up by corners only the corners end the search.
        let seconds = isLiningUpTheRoom ? 0 : reading.secondsSinceStart
        lastSearchSeconds = seconds
        finding.observe(secondsSinceStart: seconds, isMatched: reading.isFound)
        guard finding != roomFinding else { return }
        roomFinding = finding
        guard finding.phase != before else { return }
        // Task 120, audit item 9: whether the vent model was still loading while the room was searched for, and the
        // light, so a field log can tell whether either slowed the search.
        let away = reading.sessionSeconds.map { " sessionSeconds=" + String(format: "%.1f", $0) } ?? ""
        let facts = finding.phase == .found ? " ventModelLoaded=\(VentDetectorModel.shared.loadMilliseconds != nil) "
            + "light=\(frameSource.lightLumens.map { String(format: "%.0f", $0) } ?? "none") from=\(before.rawValue)" : ""
        logFrame("come back: \(finding.phase.rawValue) after \(String(format: "%.1f", reading.secondsSinceStart)) s" + away + facts)
        guard finding.phase == .found else { return }
        Task { [weak self] in
            guard let self else { return }
            self.resumeCandidateDetection()
            await self.openPlacing()
            self.cornerLineUpCheckEnded()
            let step = RoomComeBackStep.of(
                finding: finding.phase, frameState: self.sessionManager.worldFrameState,
                isVerifyingFrame: self.frameSource.isVerifyingFrame, hasGivenUp: self.frameSource.hasGivenUpOnFrame
            )
            self.logFrame("come back: after the position check step=\(step.rawValue) "
                + "check=\(self.sessionManager.lastFrameVerificationOutcome?.rawValue ?? "notRun") placingOpen=\(self.isPlacementAllowedNow)")
        }
    }

    /// Positions placed in AR in a session that was started from the saved map say so in their
    /// provenance (`placedAfterRelocalization`).
    func markPlacementsOfThisVisit() async {
        await editor.setPlacesAfterRelocalization(frameSource.cameBackFromTheSavedMap(for: roomID))
        await editor.setFrameAlignment(sessionManager.frameAlignment)
    }

    /// The screen closes while ARKit still looks: the visit ends, so the room screen does not
    /// say that the session is active.
    func endVisitIfTheRoomWasNotFound() {
        guard isFindingRoom else { return }
        frameSource.endVisitBeforeTheRoomWasFound(roomID: roomID)
    }
}
