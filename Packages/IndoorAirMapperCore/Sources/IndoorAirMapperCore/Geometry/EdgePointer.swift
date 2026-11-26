import Foundation
import simd

/// Task 104, the guide's first version: the small round arrow at the screen's edge while the CO2 sensor's spot is off
/// the screen. It sits on the side to turn to and slides along the edge as the iPad turns; a spot straight behind
/// puts it at the bottom middle, pointing down and around. It leaves once the spot is on the screen.
public enum EdgePointer {
    /// Which way the spot lies, seen from above, for the arrow's VoiceOver label.
    public enum Side: String, Sendable, CaseIterable {
        case ahead, left, right, behind
    }

    public struct Pointer: Equatable, Sendable {
        /// The disc's middle, in the view's points from its top left.
        public var position: SIMD2<Float>
        /// The arrow's direction on the screen, radians: 0 points right, a quarter turn points down.
        public var angle: Float
        public var side: Side

        public init(position: SIMD2<Float>, angle: Float, side: Side) {
            self.position = position
            self.angle = angle
            self.side = side
        }
    }

    /// Nil while the target is on the screen in front of the camera. `bottomInset` keeps the arrow above what sits at
    /// the bottom of the screen (the camera screen passes `panelClearancePoints`), `topInset` below what sits at the
    /// top (Done and the status line: `topClearancePoints`, review m8).
    public static func pointer(camera: ViewCamera, target: SIMD3<Float>, inset: Float = CO2GuideConstants.edgeInsetPoints,
                               bottomInset: Float? = nil, topInset: Float? = nil) -> Pointer? {
        let size = camera.viewportSize
        let bottom = bottomInset ?? inset
        let top = topInset ?? inset
        guard size.x > 2 * inset, size.y > top + bottom, SpatialMath.isFinite(target) else { return nil }
        if let point = camera.project(target), point.x >= 0, point.y >= 0, point.x <= size.x, point.y <= size.y { return nil }
        let local = camera.cameraToWorld.inverse * SIMD4<Float>(target, 1)
        let side = side(camera: camera, target: target)
        // On the screen x goes right and y down.
        var direction = SIMD2<Float>(local.x, -local.y)
        if local.z > 0 {
            // Behind the camera: straight behind, the bottom middle pointing down; otherwise turned to by its side.
            if atan2(abs(local.x), local.z) < CO2GuideConstants.behindHalfAngleRadians {
                return Pointer(position: SIMD2(size.x / 2, size.y - bottom), angle: .pi / 2, side: side)
            }
            direction = SIMD2(local.x, 0)
        }
        guard simd_length(direction) > 1e-6, direction.x.isFinite, direction.y.isFinite else { return nil }
        direction = simd_normalize(direction)
        // From the screen's middle along the direction to the box the arrow may sit on.
        let middle = size / 2
        let reachX = middle.x - inset
        let reachY = max(direction.y > 0 ? middle.y - bottom : middle.y - top, 0)
        let scaleX = abs(direction.x) > 1e-6 ? reachX / abs(direction.x) : .infinity
        let scaleY = abs(direction.y) > 1e-6 ? reachY / abs(direction.y) : .infinity
        return Pointer(position: middle + direction * min(scaleX, scaleY), angle: atan2(direction.y, direction.x), side: side)
    }

    /// Seen from above: within 45 degrees of where the camera looks is ahead, beyond 135 behind, else left or right.
    /// A target straight above or below counts as ahead.
    public static func side(camera: ViewCamera, target: SIMD3<Float>) -> Side {
        let matrix = camera.cameraToWorld
        let forward = level(-SIMD3(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z))
        let right = level(SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z))
        let toTarget = target - camera.position
        let flat = SIMD3<Float>(toTarget.x, 0, toTarget.z)
        guard let forward, let right, simd_length(flat) > 1e-4 else { return .ahead }
        let angle = atan2(simd_dot(flat, right), simd_dot(flat, forward))
        if abs(angle) <= .pi / 4 { return .ahead }
        if abs(angle) >= 3 * .pi / 4 { return .behind }
        return angle > 0 ? .right : .left
    }

    private static func level(_ vector: SIMD3<Float>) -> SIMD3<Float>? {
        let flat = SIMD3<Float>(vector.x, 0, vector.z)
        return simd_length(flat) > 1e-4 ? simd_normalize(flat) : nil
    }
}
