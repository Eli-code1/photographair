import Foundation
import simd

// Plain data shared by HVAC detection (Task 4) and annotation editing (Task 7).
// The tracker, scorer, and estimator that produce these values live in HVACDetection/.

public enum HVACCandidateStatus: String, Codable, Sendable {
    case tracking, stable
    /// Task 33b: saved in hvac-candidates.json for a candidate that was seen but never offered.
    /// The tracker never gives this status; the list never shows such a candidate.
    case seenNotShown
}

/// Task 57: the shape a candidate was seen as. The rectangle search sees a rectangle. Task 59: the
/// six-shape vent detector of builds 54 to 92 (`HVACDetectorSettings`) gave one of its six labels (the model of
/// build 93 on gives none): a square ceiling
/// diffuser, a round diffuser, a slot diffuser, a floor register, a wall grille, a bathroom fan.
/// `round` was first kept by task 57 for a finder of round diffusers; the detector's round label
/// is the same word.
public enum HVACCandidateShape: String, Codable, Sendable, CaseIterable {
    case rectangle, round, square, slot, floor, wall, fan
}

/// Task 59: which search proposed a candidate first. Absent in a file, as in files written
/// before, it is the rectangle search.
public enum HVACCandidateSource: String, Codable, Sendable, CaseIterable {
    case rectangle, detector
}

/// A possible HVAC feature built from several camera observations. All values are running means in world space.
public struct HVACCandidate: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var center: CodableVector3
    /// Normalized running mean.
    public var normal: CodableVector3
    public var widthMeters: Float
    public var heightMeters: Float
    public var observationCount: Int
    /// Maximum distance of any observation from the mean.
    public var positionSpreadMeters: Float
    public var meanPlaneFitErrorMeters: Float
    public var meanGrilleScore: Double?
    /// Seconds from a fixed moment of the launch that saw it (task b98: never the time since the iPad started).
    public var firstSeen: TimeInterval
    public var lastSeen: TimeInterval
    public var status: HVACCandidateStatus
    /// Unit length, in the plane of `normal`, along the edge that `widthMeters` was measured on.
    /// Only the line counts, not which way along it. Nil in files written before this value
    /// existed and when no observation gave a usable direction. The vent is then posed by
    /// convention (`SpatialTransform.planeAligned(center:normal:)`).
    public var widthDirection: CodableVector3?
    /// Task 36: why a candidate that was seen is not offered. Only for status `seenNotShown`, and
    /// nil in files written before the reason was kept.
    public var setAsideReason: HVACCandidateSetAsideReason?
    /// Task 40: from the candidate's thumbnail (`HVACThumbnailFacts`). Nil without one, and in
    /// files written before.
    public var colorfulness: Double?
    public var hasFrame: Bool?
    /// Task 41: Apple's labels of the candidate's picture (`HVACPictureLook`). Nil without a
    /// picture, and in files written before.
    public var visionLabels: [HVACVisionLabel]?
    /// Task 41: the feature print of the candidate's picture, for `HVACLikeness`. Carried in memory
    /// only, never written with the candidate: the file keeps it once, with the picture's info
    /// (`HVACCandidateThumbnailInfo`), and `addingThumbnailFacts` brings it back.
    public var featurePrint: HVACFeaturePrint?
    /// Task 52: how much the picture looks like an air vent to MobileCLIP, 0 to 1
    /// (`HVACPictureLookScore`). Task b104: nil from build 88 on, since the app no longer carries the
    /// model (docs/MOBILECLIP.md); a candidate of a file of build 87 or before keeps its look, and the
    /// scorer and the outline rules still count it. Nil without a picture, and in files written before.
    public var ventLook: Double?
    /// The revision of the prompt vectors that made `ventLook`, kept as an older file has it. Nil in
    /// files written before it was kept.
    public var ventLookRevision: String?
    /// Task 57: the shape it was seen as (`HVACCandidateShape`). The file says `shape` for any
    /// shape but a rectangle; without it, as in files written before, it is a rectangle. Kept so,
    /// a rectangle read from any file equals one made here. Task 59: the label the trained
    /// detector gave most often, rectangle when the detector never saw it.
    public var shape: HVACCandidateShape {
        get { storedShape ?? .rectangle }
        set { storedShape = newValue == .rectangle ? nil : newValue }
    }
    private var storedShape: HVACCandidateShape?
    /// Task 59: the search that saw it first (`HVACCandidateSource`). Written only for the
    /// detector; absent, as in files written before, it is the rectangle search.
    public var source: HVACCandidateSource {
        get { storedSource ?? .rectangle }
        set { storedSource = newValue == .rectangle ? nil : newValue }
    }
    private var storedSource: HVACCandidateSource?
    /// Task 59: how many of the `observationCount` sightings were boxes of the trained detector.
    /// Written only when there was one; absent, as in files written before, it is 0.
    public var seenByDetector: Int {
        get { storedSeenByDetector ?? 0 }
        set { storedSeenByDetector = newValue > 0 ? newValue : nil }
    }
    private var storedSeenByDetector: Int?
    /// Task 60: the best confidence the trained detector gave any of its boxes of this candidate,
    /// 0 to 1 (`HVACDetectorSettings.minimumConfidence` or more). Nil when the detector never saw
    /// it, and in files written before; it is then not written.
    public var detectorConfidence: Double?
    /// Task 65: where the corners of the detector's boxes of this candidate came from, that of
    /// most of its detector sightings (`HVACBoxSource`; a tie goes to `rectangle`, the tight
    /// corners). Nil when the detector never saw it, and in files written before; it is then not
    /// written.
    public var boxSource: HVACBoxSource?
    /// Review of task 91, finding 7: true once the person brought it back (Bring Back on a dismissal or a Not a Vent).
    /// It is offered at every opening of the list whatever the vent model saw (`HVACCandidateOffer`). Not a scan mark:
    /// nothing about how a tapped vent is saved changes. Nil, and not written, otherwise and in older files.
    public var broughtBack: Bool?
    /// Task 115: true when taps again and again on its spot during the scan brought up its outline (`ScanTapBringUpRule`),
    /// so the person asked for it although the scan kept it hidden. Nil, and not written, otherwise and in older files.
    public var broughtUpByTaps: Bool?
    /// Task b111, fix round 1: how many of its sightings were a detector box laid on the plane of its single center
    /// hit (`HVACBoxSource.detectorPlane`), whose facing can be the louvers'. Written whenever the detector said where
    /// its boxes came from, 0 included; nil when it never did (the rectangle search's own candidate), and in files
    /// written before.
    public var centerHitSightings: Int?

    /// Task b115, fix round 1: the mean facing of its four-corner sightings only (the rectangle search's own, and detector
    /// boxes that took a rectangle's corners; task 87: and detector boxes whose depth gave a plane, `depthPlaneSightings`),
    /// center hits left out, and how many there were. Written only when there
    /// was at least one; nil in files written before, which then behave as before. `normal` stays the mean of every
    /// sighting.
    public var cornerNormal: CodableVector3?
    public var cornerSightings: Int?
    /// Task b115, fix round 2 (review finding 1): how well its four-corner sightings agree, the length of the mean of
    /// their unit normals (1 when every view read the same facing, less the more they differ). A slanted face is one
    /// rigid plane, so every view reads it alike; a flat register whose far corners catch the wall reads a different
    /// lean from every place the camera stood. Written with `cornerNormal`; nil in files written before.
    public var cornerAgreement: Double?
    /// Task 87: how many of `cornerSightings` were boxes of the vent model whose facing the depth inside them measured
    /// (`HVACDetectorBoxDepth`): those count with the four-corner sightings in `cornerNormal`, `cornerSightings` and
    /// `cornerAgreement`, a facing measured as a plane either way. Written only when there was one; nil in files
    /// written before.
    public var depthPlaneSightings: Int?

    /// Task 87: every measured sighting was a depth fit, so the plate's corners were never measured: the vent
    /// model's box is a loose box around the vent, and only its middle was read (`HVACDetectorBoxDepth.innerShare`).
    public var facingIsMeasuredOnlyByDepth: Bool {
        guard let depthPlaneSightings, let cornerSightings, depthPlaneSightings > 0 else { return false }
        return depthPlaneSightings >= cornerSightings
    }

    /// Task b111, fix round 1: true when its facing is a plane fit through four corners in every sighting: the
    /// rectangle search's own candidate, or one whose detector boxes all took a rectangle's corners. Only such a
    /// facing gives a vent its tilt. An older file that doesn't say counts as not measured that way.
    public var isMeasuredAtItsCorners: Bool {
        if boxSource == nil { return seenByDetector == 0 }
        return centerHitSightings == 0
    }

    /// Task b115, fix round 1 (the controller's ruling: one center hit no longer throws away a vent's four-corner
    /// readings): the mean facing of its four-corner sightings when there were at least
    /// `minimumCornerSightingsForFacing`, its center hits ignored. Fix round 2: and only when they agree, on average
    /// within b111's flat limit (`meaningfulLeanDegrees`) of their mean (`cornerAgreement` at least its cosine). Nil
    /// otherwise, and in files written before.
    public var cornerFacing: CodableVector3? {
        guard let cornerNormal, let cornerSightings, cornerSightings >= HVACDetectionConstants.minimumCornerSightingsForFacing,
              simd_length(cornerNormal.simd) > .ulpOfOne, cornerSightingsAgree == true else { return nil }
        return cornerNormal
    }

    /// Fix round 2: whether the four-corner sightings agree (see `cornerFacing`); nil when that is not known.
    public var cornerSightingsAgree: Bool? {
        guard let cornerAgreement, cornerAgreement.isFinite else { return nil }
        return cornerAgreement >= Double(cos(VentSurfaceSnapConstants.meaningfulLeanDegrees * .pi / 180))
    }

    /// Task b115: the facing b111's tilt may come from. The four-corner facing when there is one (fix round 1). When
    /// there are enough four-corner sightings to tell, and they disagree, none (fix round 2). Otherwise its own normal
    /// when every sighting was measured at its corners (b111, unchanged), else none.
    public var trustedFacing: CodableVector3? {
        if let cornerFacing { return cornerFacing }
        if let cornerSightings, cornerSightings >= HVACDetectionConstants.minimumCornerSightingsForFacing, cornerSightingsAgree == false {
            return nil
        }
        return isMeasuredAtItsCorners ? normal : nil
    }

    /// Fix round 2 (review finding 2): the tilt is taken only from the trusted facing itself. True when this candidate
    /// faces it (within half a degree): the room rules gave it that facing, or it is its own normal. A candidate whose
    /// normal is still the mean of every sighting, center hits in it, or a surface's facing the rules laid it flat
    /// with, is false.
    public var facesItsTrustedFacing: Bool {
        guard let trusted = trustedFacing?.simd, simd_length(trusted) > .ulpOfOne, simd_length(normal.simd) > .ulpOfOne else { return false }
        return simd_dot(simd_normalize(trusted), simd_normalize(normal.simd)) >= cos(0.5 * Float.pi / 180)
    }

    private enum CodingKeys: String, CodingKey {
        case id, center, normal, widthMeters, heightMeters, observationCount, positionSpreadMeters, meanPlaneFitErrorMeters
        case meanGrilleScore, firstSeen, lastSeen, status, widthDirection, setAsideReason, colorfulness, hasFrame, visionLabels
        case ventLook, ventLookRevision, detectorConfidence, boxSource, centerHitSightings, cornerNormal, cornerSightings, cornerAgreement
        case depthPlaneSightings
        case broughtBack
        case broughtUpByTaps
        case storedShape = "shape"
        case storedSource = "source"
        case storedSeenByDetector = "seenByDetector"
    }

    public init(
        id: UUID = UUID(),
        center: CodableVector3,
        normal: CodableVector3,
        widthMeters: Float,
        heightMeters: Float,
        observationCount: Int,
        positionSpreadMeters: Float,
        meanPlaneFitErrorMeters: Float,
        meanGrilleScore: Double? = nil,
        firstSeen: TimeInterval,
        lastSeen: TimeInterval,
        status: HVACCandidateStatus,
        widthDirection: CodableVector3? = nil,
        setAsideReason: HVACCandidateSetAsideReason? = nil
    ) {
        self.id = id
        self.center = center
        self.normal = normal
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.observationCount = observationCount
        self.positionSpreadMeters = positionSpreadMeters
        self.meanPlaneFitErrorMeters = meanPlaneFitErrorMeters
        self.meanGrilleScore = meanGrilleScore
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.status = status
        self.widthDirection = widthDirection
        self.setAsideReason = setAsideReason
    }
}

/// Floor and ceiling heights (world Y, meters) when the room scan provides them.
public struct RoomSpatialContext: Equatable, Sendable {
    public var floorY: Float?
    public var ceilingY: Float?

    public init(floorY: Float? = nil, ceilingY: Float? = nil) {
        self.floorY = floorY
        self.ceilingY = ceilingY
    }
}

public enum HVACSurfaceContext: String, Codable, Sendable {
    case ceiling, upperWall, lowerWall, floor, furnitureHeightSurface, unknown
}

/// The only form in which a detection score is shown to people (spec §31).
public enum HVACConfidenceLevel: String, Codable, Sendable {
    case low, medium, high
}

public struct HVACCandidateScore: Equatable, Sendable {
    /// Heuristic points 0...100. Not a probability.
    public var total: Int
    public var level: HVACConfidenceLevel
    public var surfaceContext: HVACSurfaceContext
    /// Factor name to points, for diagnostics.
    public var components: [String: Int]

    public init(total: Int, level: HVACConfidenceLevel, surfaceContext: HVACSurfaceContext, components: [String: Int] = [:]) {
        self.total = total
        self.level = level
        self.surfaceContext = surfaceContext
        self.components = components
    }
}
