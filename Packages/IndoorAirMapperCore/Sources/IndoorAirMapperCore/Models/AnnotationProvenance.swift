import Foundation

/// How a 3D position was obtained.
///
/// `roomModelTap`: tapped on the saved room model in the 3D review, after the scan, without AR. The
/// position is where the camera ray met the stored RoomPlan geometry (possibly nudged by hand in
/// 1 cm steps), so it is only as good as that geometry.
public enum PlacementMethod: String, Codable, Sendable, CaseIterable {
    case lidarRaycast, visionProjection, manualEntry, fixture, roomModelTap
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

/// Who chose which way a sampler faces. Set only on samplers placed where the facing was shown and
/// could be turned. It is also what says the facing is set at all: a facing of exactly 0 radians
/// leaves the stored rotation untouched, which alone reads as "not set".
public enum SamplerFacingSource: String, Codable, Sendable, CaseIterable {
    /// The facing of an accepted placement suggestion, kept as it was.
    case suggested
    /// An accepted suggestion that the user turned before placing it.
    case suggestedThenTurnedByUser
    /// Chosen by the user while placing, without a suggested facing.
    case setByUser
}

/// Bug hunt 7: which search found a vent saved from a candidate, and that candidate. `detectionMethod` says
/// `visionRectangle` for both searches (kept so, for older readers); this says which.
public struct VentDetectionRecord: Codable, Hashable, Sendable {
    /// The rectangle search, or the vent model (`detector`).
    public var source: HVACCandidateSource
    /// For the vent model: where its boxes' corners came from (`HVACBoxSource`); nil for the rectangle search.
    public var boxSource: HVACBoxSource?
    /// The candidate it was saved from (as in hvac-candidates.json and the answers).
    public var candidateID: UUID?
    /// Task 115: true when taps again and again on its spot during the scan brought up the candidate's outline
    /// (`HVACCandidate.broughtUpByTaps`). Missing otherwise and in files written before.
    public var broughtUpByTaps: Bool?

    public init(source: HVACCandidateSource, boxSource: HVACBoxSource? = nil, candidateID: UUID? = nil, broughtUpByTaps: Bool? = nil) {
        self.source = source
        self.boxSource = boxSource
        self.candidateID = candidateID
        self.broughtUpByTaps = broughtUpByTaps == true ? true : nil
    }
}

/// Kept on every annotation and in every export so readers can tell observed, user-entered,
/// and estimated values apart (spec §4, §73).
public struct AnnotationProvenance: Codable, Hashable, Sendable {
    public var placementMethod: PlacementMethod
    public var classificationMethod: ClassificationMethod
    public var detectionMethod: ProvenanceDetectionMethod
    public var estimated: Bool
    public var trackingQualityAtPlacement: TrackingQuality
    /// Set only when the position was suggested by the app's placement guidance and confirmed by the user. Optional,
    /// so files written before it existed still decode.
    public var suggestion: PlacementSuggestionRecord?
    /// For a sampler: who chose its facing. Optional, so files written before it existed still decode.
    public var facing: SamplerFacingSource?
    /// Task 53: true when the position was taken in AR in a session that was started from the
    /// map saved with the scan, after the app found the room again. The position is in the frame
    /// of the scan like any other. Nil otherwise, and in files written before it existed.
    public var placedAfterRelocalization: Bool?
    /// Task 66: true for a vent saved from an outline the person tapped during the scan. Nil
    /// otherwise, and in files written before it existed.
    public var markedDuringScan: Bool?
    /// Bug hunt 7: for a vent saved from a candidate, which search found it. Nil otherwise, and in files written
    /// before it existed.
    public var detectedBy: VentDetectionRecord?
    /// Task 118 (the flow audit's M2): for a position taken with the camera after a position check, how the frame was
    /// lined up then (`FrameAlignmentRecord`). Nil otherwise, and in files written before it existed.
    public var frameAlignment: FrameAlignmentRecord?
    /// Task 133: true on a position placed on the room model (`HandPlacedFrame.isPlacedOnTheModel`) that is known to be
    /// in the scan's frame: moved there once from an older file, or placed in a room with a scan frame offset by a build
    /// that places on the model moved into the scan's frame. Such a position is never moved again. Nil everywhere else,
    /// and in every room without an offset.
    public var inTheScansFrame: Bool? = nil

    public init(
        placementMethod: PlacementMethod,
        classificationMethod: ClassificationMethod,
        detectionMethod: ProvenanceDetectionMethod,
        estimated: Bool,
        trackingQualityAtPlacement: TrackingQuality = .unknown,
        suggestion: PlacementSuggestionRecord? = nil,
        facing: SamplerFacingSource? = nil,
        placedAfterRelocalization: Bool? = nil,
        markedDuringScan: Bool? = nil,
        detectedBy: VentDetectionRecord? = nil,
        frameAlignment: FrameAlignmentRecord? = nil
    ) {
        self.placementMethod = placementMethod
        self.classificationMethod = classificationMethod
        self.detectionMethod = detectionMethod
        self.estimated = estimated
        self.trackingQualityAtPlacement = trackingQualityAtPlacement
        self.suggestion = suggestion
        self.facing = facing
        self.placedAfterRelocalization = placedAfterRelocalization
        self.markedDuringScan = markedDuringScan
        self.detectedBy = detectedBy
        self.frameAlignment = frameAlignment
    }
}
