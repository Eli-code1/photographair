/// How a 3D position was obtained.
public enum PlacementMethod: String, Codable, Sendable, CaseIterable {
    case lidarRaycast, visionProjection, manualEntry, fixture
}

/// How the kind of an annotation (for example the HVAC type) was decided.
/// `userConfirmed`: the person chose the type after an automatic detection. `aiSuggestedUserConfirmed`:
/// software suggested the type (see the vent's `typeSuggestion`) and the person kept it.
public enum ClassificationMethod: String, Codable, Sendable, CaseIterable {
    case userConfirmed, aiSuggestedUserConfirmed, userEntered, unclassified
}

/// How the feature was found in the first place.
public enum ProvenanceDetectionMethod: String, Codable, Sendable, CaseIterable {
    case visionRectangle, manual, notApplicable
}

public enum TrackingQuality: String, Codable, Sendable, CaseIterable {
    case normal, limited, notAvailable, unknown
}

/// Kept on every annotation and in every export so readers can tell observed, user-entered,
/// and estimated values apart (spec §4, §73).
public struct AnnotationProvenance: Codable, Hashable, Sendable {
    public var placementMethod: PlacementMethod
    public var classificationMethod: ClassificationMethod
    public var detectionMethod: ProvenanceDetectionMethod
    public var estimated: Bool
    public var trackingQualityAtPlacement: TrackingQuality

    public init(
        placementMethod: PlacementMethod,
        classificationMethod: ClassificationMethod,
        detectionMethod: ProvenanceDetectionMethod,
        estimated: Bool,
        trackingQualityAtPlacement: TrackingQuality = .unknown
    ) {
        self.placementMethod = placementMethod
        self.classificationMethod = classificationMethod
        self.detectionMethod = detectionMethod
        self.estimated = estimated
        self.trackingQualityAtPlacement = trackingQualityAtPlacement
    }
}
