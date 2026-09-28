import simd

/// A spherical orbit camera for the 3D room review (spec §54): a target point, a distance from it,
/// and two angles. `position` and `transformMatrix` are derived, so every mutation (orbit, zoom, pan)
/// keeps them consistent automatically.
public struct OrbitCamera: Equatable, Sendable {
    /// The elevation is kept just short of straight up or down. At exactly +/-90 degrees the camera's
    /// forward direction lines up with world up, and the look-at basis below has nothing left to build
    /// a "right" vector from (its cross product degenerates to zero), which would put a NaN in
    /// `transformMatrix`. Stopping at 89.9 degrees keeps a top-down view without that failure.
    private static let minElevationRadians: Float = -5 * .pi / 180
    private static let maxElevationRadians: Float = 89.9 * .pi / 180
    /// The closest and farthest the camera may be from its target. Public so that code which picks a
    /// distance itself (the review framing) searches exactly the range that `zoom` allows, instead of
    /// keeping its own copy of the two numbers.
    public static let distanceRangeMeters: ClosedRange<Float> = 0.3...60
    private static let worldUp = SIMD3<Float>(0, 1, 0)

    public var target: SIMD3<Float>
    public var distance: Float
    public var azimuthRadians: Float
    public var elevationRadians: Float
    /// Where `orbit` keeps the elevation. The 3D review keeps the default, which never goes more
    /// than 5 degrees below the target. The HVAC candidate room view widens it, so the camera can
    /// look up at a ceiling vent from inside the room (Task 18).
    public var elevationRangeRadians: ClosedRange<Float>

    public static let defaultElevationRangeRadians: ClosedRange<Float> = minElevationRadians...maxElevationRadians
    /// Still short of straight up and down, for the reason given at `maxElevationRadians`.
    public static let fullElevationRangeRadians: ClosedRange<Float> = -maxElevationRadians...maxElevationRadians

    public init(
        target: SIMD3<Float>,
        distance: Float,
        azimuthRadians: Float,
        elevationRadians: Float,
        elevationRangeRadians: ClosedRange<Float> = OrbitCamera.defaultElevationRangeRadians
    ) {
        self.target = target
        self.distance = distance
        self.azimuthRadians = azimuthRadians
        self.elevationRadians = elevationRadians
        self.elevationRangeRadians = elevationRangeRadians
    }

    /// A three-quarter perspective view that frames the whole bounding box.
    public static func framing(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) -> OrbitCamera {
        OrbitCamera(
            target: (boundsMin + boundsMax) / 2,
            distance: framingDistance(boundsMin: boundsMin, boundsMax: boundsMax),
            azimuthRadians: .pi / 4,
            elevationRadians: .pi / 6
        )
    }

    /// Looking straight down at the room, for the plan-view toggle in room review.
    public static func topView(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) -> OrbitCamera {
        OrbitCamera(
            target: (boundsMin + boundsMax) / 2,
            distance: framingDistance(boundsMin: boundsMin, boundsMax: boundsMax),
            azimuthRadians: 0,
            elevationRadians: maxElevationRadians
        )
    }

    /// A generous multiple of the bounding box diagonal, so the camera always ends up outside the box
    /// looking in; a camera placed inside the box could have some corners behind it.
    private static func framingDistance(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) -> Float {
        let diagonal = simd_distance(boundsMin, boundsMax)
        return min(max(diagonal * 1.5, distanceRangeMeters.lowerBound), distanceRangeMeters.upperBound)
    }

    public mutating func orbit(deltaAzimuth: Float, deltaElevation: Float) {
        azimuthRadians += deltaAzimuth
        elevationRadians = min(max(elevationRadians + deltaElevation, elevationRangeRadians.lowerBound), elevationRangeRadians.upperBound)
    }

    public mutating func zoom(scale: Float) {
        distance = min(max(distance * scale, Self.distanceRangeMeters.lowerBound), Self.distanceRangeMeters.upperBound)
    }

    /// Slides the whole rig sideways and vertically relative to the current view, keeping the same
    /// distance and angles. `target` and `position` move by the same vector because `position` is
    /// always `target` plus a fixed offset derived from distance/azimuth/elevation.
    public mutating func pan(deltaRight: Float, deltaUp: Float) {
        let forward = simd_normalize(target - position)
        let right = rightVector(forward: forward)
        let up = simd_cross(right, forward)
        target += right * deltaRight + up * deltaUp
    }

    /// At azimuth 0 and elevation 0 the camera sits on the target's world +Z side (offset (0, 0,
    /// distance)), looking back toward -Z. Increasing azimuth orbits the camera toward world +X;
    /// increasing elevation lifts it toward world +Y. The app task can rely on this to, for example,
    /// place a compass or decide which way "orbit right" should turn the dial.
    public var position: SIMD3<Float> {
        let cosElevation = cos(elevationRadians)
        let offset = SIMD3<Float>(
            distance * cosElevation * sin(azimuthRadians),
            distance * sin(elevationRadians),
            distance * cosElevation * cos(azimuthRadians)
        )
        return target + offset
    }

    /// Camera-to-world transform (not a view matrix): +Y up, looking at `target`, local -Z forward.
    public var transformMatrix: simd_float4x4 {
        let cameraPosition = position
        // The local Z axis conventionally points away from what the camera is looking at.
        let zAxis = simd_normalize(cameraPosition - target)
        let xAxis = rightVector(forward: -zAxis)
        let yAxis = simd_cross(zAxis, xAxis)
        return simd_float4x4(
            SIMD4<Float>(xAxis, 0),
            SIMD4<Float>(yAxis, 0),
            SIMD4<Float>(zAxis, 0),
            SIMD4<Float>(cameraPosition, 1)
        )
    }

    /// The camera's right vector for a given forward direction, using world up as the reference.
    /// `cross(forward, worldUp)`, in that order: this is what makes local +X actually point right and
    /// local +Y actually point up for a camera that looks down its local -Z axis (RealityKit's
    /// convention). Swapping the operands (as a previous version of this method did) flips the sign of
    /// every axis built from it, rolling the whole camera 180 degrees about its own view direction:
    /// everything upside down and mirrored left/right, and "pan right" moving left.
    /// Kept clamped away from +/-90 degrees elevation (see the comment on `maxElevationRadians`) so
    /// `forward` never lines up with world up and this cross product never collapses to zero.
    private func rightVector(forward: SIMD3<Float>) -> SIMD3<Float> {
        simd_normalize(simd_cross(forward, Self.worldUp))
    }
}
