import Foundation
import simd

/// One camera frame's rectangle, already projected into ARKit world space by raycasting each
/// corner (spec §29). `HVACCandidateTracker` clusters a stream of these into one `HVACCandidate`.
public struct HVACWorldObservation: Equatable, Sendable {
    public var center: SIMD3<Float>
    /// Unit length, pointing toward the camera side of the plane. This is a surface orientation,
    /// not the airflow discharge direction (same distinction as `HVACAnnotation.surfaceNormal`, spec §40).
    public var normal: SIMD3<Float>
    public var widthMeters: Float
    public var heightMeters: Float
    public var planeFitErrorMeters: Float
    public var visionConfidence: Float
    public var grilleScore: Double?
    public var timestamp: TimeInterval

    public init(
        center: SIMD3<Float>,
        normal: SIMD3<Float>,
        widthMeters: Float,
        heightMeters: Float,
        planeFitErrorMeters: Float,
        visionConfidence: Float,
        grilleScore: Double? = nil,
        timestamp: TimeInterval
    ) {
        self.center = center
        self.normal = normal
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.planeFitErrorMeters = planeFitErrorMeters
        self.visionConfidence = visionConfidence
        self.grilleScore = grilleScore
        self.timestamp = timestamp
    }
}
