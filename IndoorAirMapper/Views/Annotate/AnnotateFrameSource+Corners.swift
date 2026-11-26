import IndoorAirMapperCore
import UIKit

/// Task 110: the session's side of lining the room up by two corners (`CornerLineUp`,
/// docs/AR-SESSION-RULES.md "Lining the room up by two corners").
extension SessionManagerFrameSource {
    func beginLineUpByCorners(roomID: UUID) -> Bool {
        environment.arSessionManager.beginLineUpByCorners(roomID)
    }

    func findTheRoomAgain(projectID: UUID, roomID: UUID) async -> Bool {
        await RoomSessionController(environment: environment).beginComeBack(projectID: projectID, roomID: roomID, again: true)
    }

    var isLiningUpByCorners: Bool {
        environment.arSessionManager.isLiningUpByCorners
    }

    func lineUpSamples() -> DepthSampleBatch {
        DepthSampler(sessionManager: environment.arSessionManager).depthSamples()
    }

    func cornerTap(viewPoint: CGPoint, viewportSize: CGSize, orientation: UIInterfaceOrientation) -> CornerTap? {
        RaycastService(sessionManager: environment.arSessionManager).cornerTap(viewPoint: viewPoint, viewportSize: viewportSize, orientation: orientation)
    }

    func applyCornerLineUp(_ correction: FrameCorrection, roomID: UUID) -> Bool {
        environment.arSessionManager.lineUpByCorners(correction, roomID: roomID)
    }

    var comeBackMeasures: ComeBackMeasures {
        environment.arSessionManager.comeBackMeasures
    }

    func noteCornerUse(_ use: ComeBackMeasures.CornerUse) {
        environment.arSessionManager.noteCornerUse(use)
    }
}
