import ARKit
import IndoorAirMapperCore

/// A value snapshot of what one ARFrame says about the session.
/// The frame itself is never kept: holding ARFrames starves the camera pipeline (spec §150).
struct ARSessionStatus: Equatable {
    static let pollingInterval: Duration = .milliseconds(500)
    static let noFrameDescription = "not available"

    var trackingQuality: TrackingQuality
    var meshAnchorCount: Int
    var worldMappingDescription: String

    static let notRunning = ARSessionStatus(
        trackingQuality: .unknown,
        meshAnchorCount: 0,
        worldMappingDescription: noFrameDescription
    )

    var trackingMessage: String? {
        switch trackingQuality {
        case .limited, .notAvailable:
            return PlacementError.trackingTooPoor.errorDescription
        case .normal, .unknown:
            return nil
        }
    }

    @MainActor
    static func read(from session: ARSession) -> ARSessionStatus {
        guard let frame = session.currentFrame else { return notRunning }
        return ARSessionStatus(
            trackingQuality: quality(of: frame.camera.trackingState),
            meshAnchorCount: frame.anchors.reduce(0) { $1 is ARMeshAnchor ? $0 + 1 : $0 },
            worldMappingDescription: description(of: frame.worldMappingStatus)
        )
    }

    static func quality(of state: ARCamera.TrackingState) -> TrackingQuality {
        switch state {
        case .normal:
            return .normal
        case .limited:
            return .limited
        case .notAvailable:
            return .notAvailable
        }
    }

    static func description(of status: ARFrame.WorldMappingStatus) -> String {
        switch status {
        case .notAvailable:
            return "not available"
        case .limited:
            return "limited"
        case .extending:
            return "extending"
        case .mapped:
            return "mapped"
        @unknown default:
            return "unknown"
        }
    }
}
