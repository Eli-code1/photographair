import ARKit

enum DeviceCapability {
    /// Scene reconstruction with classification needs the LiDAR scanner, so this is the spec §8
    /// LiDAR check. It is false in the simulator and on iPads without LiDAR. There is no degraded mode.
    static var isLiDARSupported: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
    }
}
