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

    /// The line of the search, nil once the room was found.
    var roomFindingLine: String? {
        isFindingRoom ? roomFinding?.line : nil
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
        roomFinding?.keepLooking()
        logFrame("come back: keep looking")
    }

    /// Called on every refresh. When ARKit has found the room, placing is opened once.
    func watchRoomFinding() {
        watchCornerLineUp()
        guard var finding = roomFinding, isFindingRoom, finding.phase != .notFound,
              let reading = frameSource.roomFindingReading(for: roomID) else { return }
        let before = finding.phase
        // Task 110: while the room is lined up by corners only the corners end the search.
        finding.observe(secondsSinceStart: isLiningUpTheRoom ? 0 : reading.secondsSinceStart, isMatched: reading.isFound)
        guard finding != roomFinding else { return }
        roomFinding = finding
        guard finding.phase != before else { return }
        logFrame("come back: \(finding.phase.rawValue) after \(String(format: "%.1f", reading.secondsSinceStart)) s")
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
