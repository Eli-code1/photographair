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
    /// The same for the package (task 53), nil without a frame.
    var worldMapping: WorldMappingStatus?

    static let notRunning = ARSessionStatus(
        trackingCondition: .noFrame,
        meshAnchorCount: 0,
        worldMappingDescription: noFrameDescription,
        worldMapping: nil
    )

    var trackingQuality: TrackingQuality {
        trackingCondition.quality
    }

    /// `frame` comes from `ARSessionManager.currentFrameWhileRunning`, never from the session
    /// directly: the last frame of a session that stopped stays readable and says "normal".
    @MainActor
    static func read(frame: ARFrame?) -> ARSessionStatus {
        guard let frame else { return notRunning }
        return ARSessionStatus(
            trackingCondition: condition(of: frame.camera.trackingState),
            meshAnchorCount: frame.anchors.reduce(0) { $1 is ARMeshAnchor ? $0 + 1 : $0 },
            worldMappingDescription: description(of: frame.worldMappingStatus),
            worldMapping: mapping(of: frame.worldMappingStatus)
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

    static func mapping(of status: ARFrame.WorldMappingStatus) -> WorldMappingStatus {
        switch status {
        case .notAvailable: return .notAvailable
        case .limited: return .limited
        case .extending: return .extending
        case .mapped: return .mapped
        @unknown default: return .notAvailable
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
