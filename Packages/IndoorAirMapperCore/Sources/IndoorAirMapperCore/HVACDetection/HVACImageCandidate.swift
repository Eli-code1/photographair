import CoreGraphics

/// Task 65: where the corners of a box of the trained detector came from. The detector gives an
/// upright box around the vent, not the vent's corners; raycast as corners, the far ones of a vent
/// turned in the picture and seen at a slant landed far away on the floor or on another surface.
public enum HVACBoxSource: String, Codable, Sendable, CaseIterable {
    /// A rectangle of the rectangle search inside the box, of at least
    /// `ImageCornerConversion.tightRectangleMinimumAreaShare` of its area: its corners are tight.
    case rectangle
    /// The box's center raycast once, and the box laid on the plane of that hit with the size the
    /// box has in the picture at that depth.
    case detectorPlane
}

/// A rectangle found in one camera frame, before it is projected into 3D (spec §27, §29).
/// Corners are normalized 0...1 with the origin at the TOP LEFT of the image, matching how
/// `VNRectangleObservation` reports its corners. This type never touches pixels itself; the
/// optional `grilleScore` is filled in by `GrilleTextureAnalyzer` from the image region Vision found.
public struct HVACImageCandidate: Equatable, Sendable {
    public var topLeft: CGPoint
    public var topRight: CGPoint
    public var bottomRight: CGPoint
    public var bottomLeft: CGPoint
    public var visionConfidence: Float
    public var grilleScore: Double?
    /// Task 59: the search that found it, and the shape it was seen as: a rectangle of the
    /// rectangle search, or a box of the trained detector with the shape of its label.
    public var source: HVACCandidateSource = .rectangle
    public var shape: HVACCandidateShape = .rectangle
    /// Task 65: for a box of the trained detector, where its corners came from: a rectangle of the
    /// rectangle search inside the box, or the box laid on the surface at its center
    /// (`HVACDetectorBoxPlacement`). Nil for a rectangle of the rectangle search itself.
    public var boxSource: HVACBoxSource?

    public init(
        topLeft: CGPoint,
        topRight: CGPoint,
        bottomRight: CGPoint,
        bottomLeft: CGPoint,
        visionConfidence: Float,
        grilleScore: Double? = nil
    ) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
        self.visionConfidence = visionConfidence
        self.grilleScore = grilleScore
    }
}
