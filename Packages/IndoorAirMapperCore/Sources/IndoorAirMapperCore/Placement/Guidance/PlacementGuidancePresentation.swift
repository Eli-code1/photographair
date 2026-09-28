import Foundation

/// What the review's "Suggest a Spot" panel shows, decided here so the view only displays it.
extension PlacementGuidanceResult {
    /// True when the advisor said no vents are marked, so the panel offers to mark one.
    public var noVentsMarked: Bool {
        notKnown.contains(PlacementGuidanceAdvisor.noVentsSentence)
    }
}
