import Foundation
import simd

/// Clusters a stream of `HVACWorldObservation`s into stable candidates (spec §32, §33): the same
/// vent seen across many frames should become one candidate, not one per frame. A live scan can
/// last many minutes at roughly 2 observations per second per visible rectangle, and noise can
/// create many short-lived candidates, so every candidate is kept as O(1)-per-ingest running sums
/// rather than a replayed history, and the number of unconfirmed candidates is bounded. Only the
/// public `HVACCandidate` summary of a cluster is ever exposed. The running sums and their means
/// are `Tracked`, in HVACCandidateTracker+Sums.swift.
public struct HVACCandidateTracker: Sendable {
    /// cos(mergeNormalAngleDegrees), computed once so merging a normal never needs a runtime
    /// trig call on the hot path. Derived from the constant (not hardcoded) so the two can never drift apart.
    private static let mergeNormalCosineThreshold: Float = cos(HVACDetectionConstants.mergeNormalAngleDegrees * .pi / 180)
    private static let planeBoxMergeNormalCosineThreshold: Float = cos(HVACDetectionConstants.planeBoxMergeNormalAngleDegrees * .pi / 180)

    private var tracked: [Tracked] = []
    /// Resolved spots: rejected candidates and HVAC features that already exist (confirmed or
    /// placed by hand). An observation near one is dropped, so a resolved vent never comes back
    /// as a new candidate (spec §33, §166).
    /// Bug hunt 3: with their facing and size when known (`HVACResolvedSpot`).
    private var suppressedSpots: [HVACResolvedSpot] = []
    /// Review of task 115, S3: candidates repeated taps brought up during the scan. Kept, still tracking, whatever their
    /// age or the cap, until `releaseHolds` (the capture ends).
    private var held: Set<UUID> = []

    /// `suppressedCenters`: positions of the room's saved HVAC annotations, so a vent that is
    /// already recorded is not suggested again.
    /// Bug hunt 3: `suppressedSpots` with their facing and size (saved vents, dismissed candidates).
    public init(rejected: [RejectedHVACCandidate] = [], suppressedCenters: [SIMD3<Float>] = [], suppressedSpots: [HVACResolvedSpot] = []) {
        for spot in rejected.map(HVACResolvedSpot.init(rejected:)) + suppressedCenters.map({ HVACResolvedSpot(center: $0) }) + suppressedSpots {
            suppress(spot)
        }
    }

    /// Ignores future observations within `rejectedSuppressionRadiusMeters` of `center`, also for
    /// a spot this tracker never tracked (for example a candidate carried over from the file).
    /// A spot known only by its place: everything within the radius is dropped, as before.
    public mutating func suppress(center: SIMD3<Float>) {
        suppress(HVACResolvedSpot(center: center))
    }

    /// Bug hunt 3: only sightings of the same thing (`HVACResolvedSpot.isSameThing`) are dropped.
    public mutating func suppress(_ spot: HVACResolvedSpot) {
        guard spot.center.x.isFinite, spot.center.y.isFinite, spot.center.z.isFinite else { return }
        suppressedSpots.append(spot)
    }

    /// Task 58, "Bring Back" of a candidate dismissed during the scan: the spots suppressed within
    /// `liftToleranceMeters` of `center` are let go, so the place can be seen again. Spots further
    /// away (other rejections, saved vents) stay. Returns how many were let go.
    @discardableResult
    public mutating func liftSuppression(around center: SIMD3<Float>) -> Int {
        let before = suppressedSpots.count
        suppressedSpots.removeAll { simd_distance($0.center, center) <= HVACDetectionConstants.liftToleranceMeters }
        return before - suppressedSpots.count
    }

    /// Audit VENT-14, Bring Back of a dismissed candidate: the spots of the same thing within its own reach (half its
    /// longer side, at least `liftToleranceMeters`) are let go: the shown spot and the tracker's own mean, which differ
    /// for a vent joined from parts (12.5 cm for a 0.50 m register of two halves). Another thing there stays away.
    @discardableResult
    public mutating func liftSuppression(of candidate: HVACCandidate) -> Int {
        let reach = max(HVACDetectionConstants.liftToleranceMeters, max(candidate.widthMeters, candidate.heightMeters) / 2)
        let spot = HVACResolvedSpot(candidate: candidate)
        let before = suppressedSpots.count
        suppressedSpots.removeAll { other in
            let distance = simd_distance(other.center, candidate.center.simd)
            return distance <= HVACDetectionConstants.liftToleranceMeters || (distance <= reach && spot.isSameThing(as: other))
                || Self.isPart(other, of: spot)
        }
        return before - suppressedSpots.count
    }

    /// Review of task 96, L8: a part of a register joined from parts, suppressed when the row was dismissed or saved. The
    /// same thing allows no side more than 3 times another, so a 17 cm part of a 68 cm register isn't the same thing as
    /// the row; it is its part when its center lies in the row's plane within half the row's longer side, it faces the
    /// row's way (within `roomSurfaceFacingDegrees`), and it is no larger than the row.
    static func isPart(_ other: HVACResolvedSpot, of row: HVACResolvedSpot) -> Bool {
        guard let width = row.widthMeters, let height = row.heightMeters, let rowNormal = row.normal, simd_length(rowNormal) > .ulpOfOne,
              let otherNormal = other.normal, simd_length(otherNormal) > .ulpOfOne else { return false }
        let normal = simd_normalize(rowNormal)
        guard simd_dot(normal, simd_normalize(otherNormal)) >= cos(HVACDetectionConstants.roomSurfaceFacingDegrees * .pi / 180) else { return false }
        let tolerance = HVACDetectionConstants.nestingToleranceMeters
        let longer = max(width, height)
        if let otherWidth = other.widthMeters, let otherHeight = other.heightMeters, max(otherWidth, otherHeight) > longer + tolerance { return false }
        let offset = other.center - row.center
        let along = simd_dot(offset, normal)
        guard abs(along) <= HVACDetectionConstants.roomSurfaceDistanceMeters else { return false }
        return simd_length(offset - normal * along) <= longer / 2 + tolerance
    }

    /// Review 2, L3: lets go of this spot, not every spot near its center. Review 3, N4: with it go the spots within
    /// `liftToleranceMeters` of it that are the same thing (the tracked candidate's own spot and its folded parts,
    /// suppressed when it was saved), so a deleted vent's place is seen again; another thing there stays away.
    /// Review of task 96, L8: and the parts of a register joined from parts (`isPart`); `keeping` (the room's other saved
    /// vents) stay away whatever lies where.
    @discardableResult
    public mutating func lift(_ spot: HVACResolvedSpot, keeping: [HVACResolvedSpot] = []) -> Int {
        let before = suppressedSpots.count
        suppressedSpots.removeAll { other in
            guard !keeping.contains(other) else { return false }
            return other == spot || (simd_distance(other.center, spot.center) <= HVACDetectionConstants.liftToleranceMeters && spot.isSameThing(as: other))
                || Self.isPart(other, of: spot)
        }
        return before - suppressedSpots.count
    }

    /// Bug hunt 2: returns the id of the candidate the sighting joined or started, so its picture goes to that
    /// candidate (not to the nearest one); nil when the sighting was dropped.
    @discardableResult
    public mutating func ingest(_ observation: HVACWorldObservation) -> UUID? {
        // Degenerate geometry should never crash the tracker (Review Focus 3); an observation
        // that is not finite cannot usefully be clustered or averaged, so it is dropped.
        guard isFinite(observation) else { return nil }

        let isNearResolvedSpot = suppressedSpots.contains { $0.isSameThing(as: observation) }
        if isNearResolvedSpot { return nil }

        for index in tracked.indices where matches(observation, tracked[index]) {
            tracked[index].absorb(observation)
            return tracked[index].id
        }

        let id = UUID()
        tracked.append(Tracked(id: id, first: observation))

        enforceTrackingCandidateCap()
        return tracked.contains { $0.id == id } ? id : nil
    }

    /// Removes the candidate and remembers its spot so future observations there are ignored
    /// (spec §32 "Rejected-candidate handling"). Returns nil if the ID does not match a tracked candidate.
    public mutating func reject(candidateID: UUID, at date: Date) -> RejectedHVACCandidate? {
        guard let index = tracked.firstIndex(where: { $0.id == candidateID }) else { return nil }
        let candidate = tracked.remove(at: index)
        let rejectedCandidate = RejectedHVACCandidate(
            center: CodableVector3(candidate.meanCenter),
            widthMeters: Double(candidate.meanWidth),
            heightMeters: Double(candidate.meanHeight),
            rejectedAt: date
        )
        suppress(Self.spot(of: candidate))
        return rejectedCandidate
    }

    /// Task 60, fix round 1: a tap on an outline during the scan is the person saying "this is a
    /// vent". The candidate is stable from the tap on, whatever its sightings (an early outline of
    /// the detector has 2), so it is kept, never pruned as stale, saved, and offered after the
    /// scan like any marked candidate. Stability stays a one-way door. False for an unknown id.
    @discardableResult
    public mutating func markStable(candidateID: UUID) -> Bool {
        guard let index = tracked.firstIndex(where: { $0.id == candidateID }) else { return false }
        tracked[index].status = .stable
        return true
    }

    /// Review of task 115, S3: keeps a tracking candidate through `pruneStale` and the cap without making it stable,
    /// so it is outlined while the person looks for it and still offered only when kept. False for an unknown id.
    @discardableResult
    public mutating func hold(candidateID: UUID) -> Bool {
        guard tracked.contains(where: { $0.id == candidateID }) else { return false }
        held.insert(candidateID)
        return true
    }

    /// The capture ended: what was held is treated as any candidate again.
    public mutating func releaseHolds() {
        held = []
    }

    /// Drops a candidate that was just confirmed as a real HVAC annotation. Its spot is
    /// suppressed, so the same vent is not tracked again and offered a second time.
    public mutating func remove(candidateID: UUID) {
        guard let index = tracked.firstIndex(where: { $0.id == candidateID }) else { return }
        suppress(Self.spot(of: tracked.remove(at: index)))
    }

    /// Removes candidates still only `.tracking` that have not been seen recently. Stable
    /// candidates are kept regardless of age, since they already earned the user's trust.
    public mutating func pruneStale(now: TimeInterval) {
        tracked.removeAll {
            $0.status == .tracking && !held.contains($0.id) && (now - $0.lastSeen) >= HVACDetectionConstants.staleCandidateSeconds
        }
    }

    public var candidates: [HVACCandidate] {
        tracked.map { $0.toCandidate() }
    }

    public var stableCandidates: [HVACCandidate] {
        candidates.filter { $0.status == .stable }
    }

    /// Test-only introspection of the bounded spread window's actual size for a candidate. Not
    /// part of the Shared Contract's public API: it exists so a test can prove the window really
    /// stays bounded across thousands of observations, without exposing tracker internals publicly.
    internal func spreadWindowCount(forCandidateID id: UUID) -> Int? {
        tracked.first(where: { $0.id == id })?.centerWindow.count
    }

    /// An observation merges into an existing candidate when its center is close, its normal
    /// points nearly the same way, and neither side has grown or shrunk by more than the
    /// allowed ratio; otherwise it is a different vent (spec §33). The sides are compared in the
    /// candidate's own orientation, so the same vent seen a quarter turn apart is one vent.
    ///
    /// When one of the two has a direction and the other has none, nothing says how the one
    /// without is turned against the other. Its sides are then compared both ways.
    private func matches(_ observation: HVACWorldObservation, _ candidate: Tracked) -> Bool {
        guard simd_distance(observation.center, candidate.meanCenter) <= HVACDetectionConstants.mergeDistanceMeters else {
            return false
        }

        let lengthProduct = simd_length(observation.normal) * simd_length(candidate.meanNormal)
        guard lengthProduct > .ulpOfOne else { return false }
        let cosine = simd_dot(observation.normal, candidate.meanNormal) / lengthProduct
        // Task 87, review M1: a box of the vent model on a plane joins one that was, further apart.
        let bothOnAPlane = observation.boxSource == .detectorPlane && candidate.planeBoxSightings > 0
        guard cosine >= (bothOnAPlane ? Self.planeBoxMergeNormalCosineThreshold : Self.mergeNormalCosineThreshold) else { return false }

        let own = candidate.inOwnOrientation(observation)
        if sidesMatch(width: own.width, height: own.height, candidate) {
            return true
        }
        if let direction = own.direction, nests(observation.center, width: own.width, height: own.height, along: direction, with: candidate) {
            return true
        }
        let onlyOneHasADirection = candidate.hasDirection != (own.direction != nil)
        return onlyOneHasADirection && sidesMatch(width: own.height, height: own.width, candidate)
    }

    /// Task 36: the sides match the mean of all sightings, as before, or any size the candidate
    /// was seen at. The whole vent then still matches after many sightings of its parts.
    private func sidesMatch(width: Float, height: Float, _ candidate: Tracked) -> Bool {
        if withinSizeRatio(width, candidate.meanWidth) && withinSizeRatio(height, candidate.meanHeight) { return true }
        return candidate.sizeGroups.contains { withinSizeRatio(width, $0.width) && withinSizeRatio(height, $0.height) }
    }

    /// Task 36: a part of a vent lies inside the whole vent. The observation and the candidate's
    /// rectangle nest when the smaller one lies inside the larger one in their plane, give or take
    /// `nestingToleranceMeters`, and neither side of the larger is more than `nestingSideRatioLimit`
    /// times the smaller's. Only for an observation and a candidate that both have a direction.
    private func nests(_ center: SIMD3<Float>, width: Float, height: Float, along direction: SIMD3<Float>, with candidate: Tracked) -> Bool {
        guard candidate.hasDirection else { return false }
        let heightDirection = simd_cross(candidate.meanNormal, direction)
        guard simd_length(heightDirection) > .ulpOfOne else { return false }
        let offset = center - candidate.representativeCenter
        let alongWidth = abs(simd_dot(offset, direction))
        let alongHeight = abs(simd_dot(offset, simd_normalize(heightDirection)))
        let own = (width: width, height: height)
        let theirs = (width: candidate.representativeWidth, height: candidate.representativeHeight)
        let (small, large) = own.width * own.height <= theirs.width * theirs.height ? (own, theirs) : (theirs, own)
        // A diffuser in a ceiling tile is not a part of the tile.
        let limit = HVACDetectionConstants.nestingSideRatioLimit
        guard small.width > 0, small.height > 0, large.width / small.width <= limit, large.height / small.height <= limit else { return false }
        let tolerance = HVACDetectionConstants.nestingToleranceMeters
        return alongWidth + small.width / 2 <= large.width / 2 + tolerance
            && alongHeight + small.height / 2 <= large.height / 2 + tolerance
    }

    private func withinSizeRatio(_ a: Float, _ b: Float) -> Bool {
        guard a > 0, b > 0 else { return false }
        let ratio = a >= b ? a / b : b / a
        return ratio <= HVACDetectionConstants.mergeSizeRatioLimit
    }

    /// Keeps the number of unconfirmed candidates bounded so a long, noisy scan cannot grow
    /// memory without limit. Only ever needs to drop at most one entry, since `ingest` appends
    /// at most one new candidate per call. Stable candidates are never counted or dropped here.
    private mutating func enforceTrackingCandidateCap() {
        let trackingIndices = tracked.indices.filter { tracked[$0].status == .tracking && !held.contains(tracked[$0].id) }
        guard trackingIndices.count > HVACDetectionConstants.maximumTrackingCandidates else { return }
        if let oldestIndex = trackingIndices.min(by: { tracked[$0].lastSeen < tracked[$1].lastSeen }) {
            tracked.remove(at: oldestIndex)
        }
    }

    private static func spot(of candidate: Tracked) -> HVACResolvedSpot {
        // Review 3, N2: a mean of center hits is not a measured facing.
        HVACResolvedSpot(center: candidate.meanCenter, normal: candidate.meanNormal, widthMeters: candidate.meanWidth, heightMeters: candidate.meanHeight,
                         facingIsMeasured: candidate.toCandidate().trustedFacing != nil)
    }

    private func isFinite(_ observation: HVACWorldObservation) -> Bool {
        let vectorsFinite = [observation.center, observation.normal].allSatisfy {
            $0.x.isFinite && $0.y.isFinite && $0.z.isFinite
        }
        let scalarsFinite = observation.widthMeters.isFinite
            && observation.heightMeters.isFinite
            && observation.planeFitErrorMeters.isFinite
            && observation.visionConfidence.isFinite
            && (observation.grilleScore?.isFinite ?? true)
            && observation.timestamp.isFinite
        return vectorsFinite && scalarsFinite
    }
}
