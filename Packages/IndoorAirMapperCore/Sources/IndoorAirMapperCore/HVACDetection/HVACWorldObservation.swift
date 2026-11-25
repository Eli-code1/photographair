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
    /// Seconds from a fixed moment of this launch (task b98: never the time since the iPad started).
    public var timestamp: TimeInterval
    /// Unit length, in the plane, along the edge the image calls the width (top left to top
    /// right). It is measured from the corners, so it says how the vent is turned in its plane.
    /// Which of the vent's two edges the image calls the width, and which end of it comes first,
    /// depends on where the camera stood. Nil when the corners gave no usable direction.
    public var widthDirection: SIMD3<Float>?
    /// Task 59: as the image candidate it came from (`HVACImageCandidate.source`, `.shape`).
    public var source: HVACCandidateSource = .rectangle
    public var shape: HVACCandidateShape = .rectangle
    /// Task 65: as the image candidate (`HVACImageCandidate.boxSource`); nil for a rectangle of the
    /// rectangle search.
    public var boxSource: HVACBoxSource?
    /// Task 87: a box of the vent model laid on the plane the depth inside it showed (`HVACDetectorBoxDepth`), so its
    /// facing was measured as a plane, as a four-corner fit's is. False for every other sighting.
    public var facingMeasuredByDepth = false

    public init(
        center: SIMD3<Float>,
        normal: SIMD3<Float>,
        widthMeters: Float,
        heightMeters: Float,
        planeFitErrorMeters: Float,
        visionConfidence: Float,
        grilleScore: Double? = nil,
        timestamp: TimeInterval,
        widthDirection: SIMD3<Float>? = nil
    ) {
        self.center = center
        self.normal = normal
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.planeFitErrorMeters = planeFitErrorMeters
        self.visionConfidence = visionConfidence
        self.grilleScore = grilleScore
        self.timestamp = timestamp
        self.widthDirection = widthDirection
    }
}
