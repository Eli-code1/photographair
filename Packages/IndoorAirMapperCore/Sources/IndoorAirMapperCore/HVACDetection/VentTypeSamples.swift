import Foundation

/// Fixed feature summaries for the diagnostics test screen, so the owner can try the suggestion
/// on a real iPad without scanning a room. Made up, not from a real scan.
public enum VentTypeSamples {
    public struct Sample: Sendable {
        public var title: String
        public var features: VentFeatureSummary
    }

    public static let builtIn: [Sample] = [
        Sample(title: "Square ceiling diffuser", features: VentFeatureSummary(
            surfaceContext: .ceiling, widthMeters: 0.60, heightMeters: 0.60,
            heightAboveFloorMeters: 2.70, roomHeightMeters: 2.75, grilleScore: 0.80
        )),
        Sample(title: "Plain wall grille", features: VentFeatureSummary(
            surfaceContext: .upperWall, widthMeters: 0.60, heightMeters: 0.40,
            heightAboveFloorMeters: 2.20, roomHeightMeters: 2.75, grilleScore: 0.70
        )),
        Sample(title: "Window", features: VentFeatureSummary(
            surfaceContext: .lowerWall, widthMeters: 1.20, heightMeters: 0.90,
            heightAboveFloorMeters: 1.40, roomHeightMeters: 2.75, grilleScore: 0.10,
            imageLabels: [VentFeatureSummary.ImageLabel(name: "window", strength: .strong)]
        )),
    ]
}
