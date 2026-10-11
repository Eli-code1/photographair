import CoreGraphics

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
