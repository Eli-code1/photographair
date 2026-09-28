import ARKit
import IndoorAirMapperCore

/// A value snapshot of what one ARFrame says about the session.
/// The frame itself is never kept: holding ARFrames starves the camera pipeline (spec §150).
struct ARSessionStatus: Equatable {
    /// How often the status is read while nothing is being restored.
    static let pollingInterval: Duration = .milliseconds(500)
    /// How often the status is read while the session holds the frame of a finished scan.
    static let trackingWatchInterval: Duration = .milliseconds(100)
    static let trackingWatchSeconds: TimeInterval = 0.1
    static let pollingSeconds: TimeInterval = 0.5
    /// How often the marker is read while the world frame is being restored.
    static let restoringInterval: Duration = .milliseconds(15)
    static let noFrameDescription = "not available"

    var trackingCondition: TrackingCondition
    var meshAnchorCount: Int
    var worldMappingDescription: String

    static let notRunning = ARSessionStatus(
        trackingCondition: .noFrame,
        meshAnchorCount: 0,
        worldMappingDescription: noFrameDescription
    )

    var trackingQuality: TrackingQuality {
        trackingCondition.quality
    }

    var trackingMessage: String? {
        trackingCondition.userMessage
    }

    /// Reads whatever frame the session has, also an old one of a session that stopped. The
    /// app reads through `ARSessionManager.currentFrameWhileRunning` and `read(frame:)`.
    @MainActor
    static func read(from session: ARSession) -> ARSessionStatus {
        read(frame: session.currentFrame)
    }

    @MainActor
    static func read(frame: ARFrame?) -> ARSessionStatus {
        guard let frame else { return notRunning }
        return ARSessionStatus(
            trackingCondition: condition(of: frame.camera.trackingState),
            meshAnchorCount: frame.anchors.reduce(0) { $1 is ARMeshAnchor ? $0 + 1 : $0 },
            worldMappingDescription: description(of: frame.worldMappingStatus)
        )
    }

    static func condition(of state: ARCamera.TrackingState) -> TrackingCondition {
        switch state {
        case .normal:
            return .normal
        case .notAvailable:
            return .notAvailable
        case .limited(let reason):
            switch reason {
            case .initializing:
                return .initializing
            case .relocalizing:
                return .relocalizing
            case .excessiveMotion:
                return .excessiveMotion
            case .insufficientFeatures:
                return .insufficientFeatures
            @unknown default:
                return .limitedForUnknownReason
            }
        }
    }

    static func quality(of state: ARCamera.TrackingState) -> TrackingQuality {
        condition(of: state).quality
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
