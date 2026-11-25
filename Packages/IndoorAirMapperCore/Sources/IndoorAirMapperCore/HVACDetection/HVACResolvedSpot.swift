import Foundation
import simd

/// Bug hunt 3: a spot that was dealt with (a rejected or dismissed candidate, a saved vent), with which way it faced
/// and its size when they are known. Before, only its center was kept, so anything within 35 cm was dropped whatever
/// it faced: a floor register below a dismissed wall grille, or a diffuser in a dismissed ceiling tile, never showed.
///
/// A sighting is the same thing when it is within `rejectedSuppressionRadiusMeters` (35 cm, as before), faces within
/// the list's `roomMemoryFacingDegrees` (30) of it, and no side differs more than the tracker's
/// `nestingSideRatioLimit` (3 times, a part of a vent is still the vent). A spot whose facing or size is not known
/// (an older record) is judged by what is known, so a spot known only by its place keeps everything within 35 cm away,
/// as before. The distance stays 35 cm: task 65's slider register was seen a second time 28 cm from its own saved
/// vent, so a tighter one would list it again.
public struct HVACResolvedSpot: Equatable, Sendable {
    public var center: SIMD3<Float>
    /// Unit; nil when not known.
    public var normal: SIMD3<Float>?
    public var widthMeters: Float?
    public var heightMeters: Float?
    /// Task 87 review 3, N2: false when the spot's own facing is the mean of sightings no plane fit measured (a
    /// dismissed or rejected candidate seen only on center hits, a record that never said). Such a facing scatters as
    /// its sightings did, so it is judged with the tracker's wider plane box limit, as an unmeasured sighting is.
    public var facingIsMeasured: Bool

    public init(center: SIMD3<Float>, normal: SIMD3<Float>? = nil, widthMeters: Float? = nil, heightMeters: Float? = nil, facingIsMeasured: Bool = true) {
        self.center = center
        self.facingIsMeasured = facingIsMeasured
        self.normal = normal.flatMap { simd_length($0) > .ulpOfOne && $0.x.isFinite && $0.y.isFinite && $0.z.isFinite ? simd_normalize($0) : nil }
        self.widthMeters = widthMeters.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.heightMeters = heightMeters.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    public init(candidate: HVACCandidate) {
        self.init(center: candidate.center.simd, normal: candidate.normal.simd, widthMeters: candidate.widthMeters, heightMeters: candidate.heightMeters,
                  facingIsMeasured: candidate.trustedFacing != nil)
    }

    /// A rejection record doesn't say how its facing was measured, so it is taken as not measured.
    public init(rejected: RejectedHVACCandidate) {
        self.init(center: rejected.center.simd, normal: rejected.normal?.simd, widthMeters: Float(rejected.widthMeters), heightMeters: Float(rejected.heightMeters),
                  facingIsMeasured: false)
    }

    /// Its facing is the saved `surfaceNormal`; a vent without one (placed by hand on a plate whose turn says
    /// nothing) is judged by its place and size only.
    public init(vent: HVACAnnotation) {
        self.init(
            center: vent.transform.position, normal: vent.surfaceNormal?.simd,
            widthMeters: vent.widthMeters.map(Float.init), heightMeters: vent.heightMeters.map(Float.init)
        )
    }

    /// Review 2, M1: `facingIsMeasured` false for a facing no plane fit measured (a vent model box laid on its center
    /// hit, a candidate with no trusted facing). Those scatter, and the tracker joins them up to its plane box limit
    /// (`planeBoxMergeNormalAngleDegrees`, 60), so the same limit judges them here; a measured facing keeps the
    /// list's 30 degrees. Review 3, N2: the wider limit holds when either this spot's facing or the other's was not
    /// measured; N3: and only within the tracker's `mergeDistanceMeters` (20 cm).
    public func isSameThing(center other: SIMD3<Float>, normal otherNormal: SIMD3<Float>, widthMeters otherWidth: Float, heightMeters otherHeight: Float,
                            within radius: Float = HVACDetectionConstants.rejectedSuppressionRadiusMeters, facingIsMeasured: Bool = true) -> Bool {
        let distance = simd_distance(center, other)
        guard distance <= radius else { return false }
        // Review 3, N3: the tracker joins unmeasured facings 60 degrees apart only within its merge distance, so the
        // wider limit holds only that near; farther out, a leaning floor register beside a low wall grille is its own.
        let bothMeasured = facingIsMeasured && self.facingIsMeasured
        let facingLimit = bothMeasured || distance > HVACDetectionConstants.mergeDistanceMeters ? HVACAnswerLearningConstants.roomMemoryFacingDegrees : HVACDetectionConstants.planeBoxMergeNormalAngleDegrees
        if let normal, simd_length(otherNormal) > .ulpOfOne,
           simd_dot(normal, simd_normalize(otherNormal)) < cos(facingLimit * .pi / 180) {
            return false
        }
        if let widthMeters, let heightMeters, otherWidth > 0, otherHeight > 0 {
            let limit = HVACDetectionConstants.nestingSideRatioLimit
            func within(_ a: Float, _ b: Float) -> Bool { max(a, b) / min(a, b) <= limit }
            let ours = (max(widthMeters, heightMeters), min(widthMeters, heightMeters))
            let theirs = (max(otherWidth, otherHeight), min(otherWidth, otherHeight))
            guard within(ours.0, theirs.0), within(ours.1, theirs.1) else { return false }
        }
        return true
    }

    /// Two spots: what is not known of `other` is left out of the test.
    public func isSameThing(as other: HVACResolvedSpot) -> Bool {
        isSameThing(center: other.center, normal: other.normal ?? .zero, widthMeters: other.widthMeters ?? 0, heightMeters: other.heightMeters ?? 0,
                    facingIsMeasured: other.facingIsMeasured)
    }

    public func isSameThing(as observation: HVACWorldObservation) -> Bool {
        let unmeasured = observation.boxSource == .detectorPlane && !observation.facingMeasuredByDepth
        return isSameThing(center: observation.center, normal: observation.normal, widthMeters: observation.widthMeters, heightMeters: observation.heightMeters, facingIsMeasured: !unmeasured)
    }

    public func isSameThing(as candidate: HVACCandidate, within radius: Float = HVACDetectionConstants.rejectedSuppressionRadiusMeters) -> Bool {
        isSameThing(center: candidate.center.simd, normal: candidate.normal.simd, widthMeters: candidate.widthMeters, heightMeters: candidate.heightMeters, within: radius,
                    facingIsMeasured: candidate.trustedFacing != nil)
    }
}
