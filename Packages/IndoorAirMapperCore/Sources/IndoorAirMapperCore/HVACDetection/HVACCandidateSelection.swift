import Foundation
import simd

/// A candidate that was seen but is not offered, and why (Task 36).
public struct HVACSetAsideCandidate: Equatable, Sendable {
    public var candidate: HVACCandidate
    public var reason: HVACCandidateSetAsideReason

    public init(candidate: HVACCandidate, reason: HVACCandidateSetAsideReason) {
        self.candidate = candidate
        self.reason = reason
    }
}

/// Task 36: which of the candidates the app saw may be offered, before any scoring. Used by the
/// list and by the pipeline when it saves, so both set aside the same candidates for the same reason.
///
/// 1. Size: the longer side at least `minimumLongerSideMeters` and at most
///    `maximumPlausibleSideMeters` (task 40), the shorter side at least `minimumShorterSideMeters`.
///    With or without a room model.
/// 2. The room model (`HVACCandidateRoomRules`), when the room has one. A kept candidate takes the
///    normal of its place: near the floor that is the floor's or the wall's normal.
/// 3. Task 41: a tile of the ceiling (`HVACCeilingTile`) without grille structure with a smaller
///    candidate with grille structure inside it is set aside as `ceilingTileAroundAnother`: the
///    smaller one is the vent. A tile with grille structure is the vent itself, and what lies
///    inside it is set aside as `partOfAnother` (task 55). Before the parts, so the tile around a
///    slot does not join the tiles beside it.
/// 4. Parts that belong together (task 40, `HVACPartUnion`): candidates in one line on the same
///    surface are one, the one seen most often, with the size of their union and all their
///    sightings. The others are set aside as `partOfAnother`. Task 55: only parts with grille
///    structure, or parts not of a tile's size whose union is within the size limit. The size
///    limit and the tile rule are applied again to what was joined.
/// 5. The same thing seen twice: candidates within `sameThingDistanceMeters` of each other on the
///    same surface are one, and the one seen more often stays. Without a room model the same
///    surface means normals within `roomSurfaceFacingDegrees` of each other.
public struct HVACCandidateSelection: Equatable, Sendable {
    /// In the order they came.
    public var kept: [HVACCandidate]
    public var setAside: [HVACSetAsideCandidate]
    /// Task 67: the kept candidates that the furniture rule let through as wall vents behind
    /// furniture (`HVACCandidatePlace.isBehindFurniture`).
    public var behindFurniture: Set<UUID>

    public init(kept: [HVACCandidate] = [], setAside: [HVACSetAsideCandidate] = [], behindFurniture: Set<UUID> = []) {
        self.kept = kept
        self.setAside = setAside
        self.behindFurniture = behindFurniture
    }

    /// Audit VENT-7: the other candidates the list folded into `row` (its parts, the same thing seen again, the tile
    /// around it). Settling the row (Vent, Not a Vent, the X) settles them too, so a sibling part does not come back as
    /// a candidate of its own. Task 87 review 3, N1: only what this selection itself set aside as a part of, the same
    /// as, or the tile around another, never a kept row and never a candidate the person tapped; of those, the ones
    /// whose center lies in the row's rectangle (give or take `nestingToleranceMeters`) or within
    /// `sameThingDistanceMeters` of its center.
    /// Review of task 96, M1: `candidates` must still hold the row. With the row gone the selection keeps its parts and
    /// second sightings as rows of their own, so nothing would be folded; that is said as none (use `settle`).
    public static func foldedInto(_ row: HVACCandidate, among candidates: [HVACCandidate], rules: HVACCandidateRoomRules?, marked: Set<UUID> = []) -> [HVACCandidate] {
        guard candidates.contains(where: { $0.id == row.id }) else { return [] }
        let selection = select(candidates, rules: rules, marked: marked)
        let whole = selection.kept.first { $0.id == row.id } ?? row
        let keptIDs = Set(selection.kept.map(\.id))
        let folding: Set<HVACCandidateSetAsideReason> = [.partOfAnother, .sameAsAnother, .ceilingTileAroundAnother]
        let ids = selection.setAside.filter { item in
            item.candidate.id != row.id && folding.contains(item.reason) && !marked.contains(item.candidate.id)
                && !keptIDs.contains(item.candidate.id) && lies(item.candidate.center.simd, in: whole)
        }.map(\.candidate.id)
        return candidates.filter { ids.contains($0.id) }
    }

    /// Review of task 96, M1: settles `row` (Vent, Not a Vent, the X) and what the list folded into it, in the one
    /// order that works. The siblings are worked out on `list` while the row is still in it, then `takeOutRow` takes
    /// the row out (the tracker's reject or remove, the carried list) and `takeOutSibling` each sibling. Returns them.
    @discardableResult
    public static func settle(
        _ row: HVACCandidate, list: [HVACCandidate], rules: HVACCandidateRoomRules?, marked: Set<UUID> = [],
        takeOutRow: () -> Void, takeOutSibling: (HVACCandidate) -> Void
    ) -> [HVACCandidate] {
        let siblings = foldedInto(row, among: list, rules: rules, marked: marked)
        takeOutRow()
        siblings.forEach(takeOutSibling)
        return siblings
    }

    /// Whether `point` lies in `row`'s rectangle in its plane, give or take `nestingToleranceMeters`, or within
    /// `sameThingDistanceMeters` of its center. Off the plane it may be as far as `sameThingDistanceMeters`.
    static func lies(_ point: SIMD3<Float>, in row: HVACCandidate) -> Bool {
        let offset = point - row.center.simd
        if simd_length(offset) <= HVACDetectionConstants.sameThingDistanceMeters { return true }
        guard simd_length(row.normal.simd) > .ulpOfOne else { return false }
        let normal = simd_normalize(row.normal.simd)
        guard abs(simd_dot(offset, normal)) <= HVACDetectionConstants.sameThingDistanceMeters else { return false }
        let tolerance = HVACDetectionConstants.nestingToleranceMeters
        guard let direction = row.widthDirection?.simd, simd_length(direction) > .ulpOfOne,
              case let height = simd_cross(normal, simd_normalize(direction)), simd_length(height) > .ulpOfOne else {
            let inPlane = offset - normal * simd_dot(offset, normal)
            return simd_length(inPlane) <= max(row.widthMeters, row.heightMeters) / 2 + tolerance
        }
        return abs(simd_dot(offset, simd_normalize(direction))) <= row.widthMeters / 2 + tolerance
            && abs(simd_dot(offset, simd_normalize(height))) <= row.heightMeters / 2 + tolerance
    }

    public static func select(_ candidates: [HVACCandidate], geometry: RoomGeometry?, levels: RoomLevelParts? = nil, marked: Set<UUID> = []) -> HVACCandidateSelection {
        select(candidates, rules: HVACCandidateRoomRules(geometry: geometry, levels: levels), marked: marked)
    }

    /// Task b119: `marked` are the candidates the person tapped during the scan. Each is kept, whatever
    /// its size, its place, or another candidate beside it: the person said it is a vent.
    public static func select(_ candidates: [HVACCandidate], rules: HVACCandidateRoomRules?, marked: Set<UUID> = []) -> HVACCandidateSelection {
        var result = HVACCandidateSelection()
        var placed: [(candidate: HVACCandidate, surface: HVACRoomSurfaceID?)] = []
        var behindFurniture = Set<UUID>()
        for candidate in candidates {
            let isMarked = marked.contains(candidate.id)
            if !isMarked, HVACCandidateRoomRules.isTooSmall(candidate)
                || min(candidate.widthMeters, candidate.heightMeters) < HVACDetectionConstants.minimumShorterSideMeters {
                result.setAside.append(HVACSetAsideCandidate(candidate: candidate, reason: .tooSmall))
                continue
            }
            if !isMarked, max(candidate.widthMeters, candidate.heightMeters) > HVACDetectionConstants.maximumPlausibleSideMeters {
                result.setAside.append(HVACSetAsideCandidate(candidate: candidate, reason: .tooLarge))
                continue
            }
            guard let rules else {
                placed.append((candidate, nil))
                continue
            }
            switch rules.verdict(for: candidate) {
            case .setAside where isMarked:
                // As it was measured, on no surface of the room model.
                placed.append((candidate, nil))
            case .setAside(let reason):
                result.setAside.append(HVACSetAsideCandidate(candidate: candidate, reason: reason))
            case .kept(let place):
                if place.isBehindFurniture { behindFurniture.insert(candidate.id) }
                var onItsSurface = candidate
                onItsSurface.normal = place.normal
                placed.append((onItsSurface, place.surface))
            }
        }

        placed = setAsideTilesAroundOthers(placed, setAside: &result.setAside, originals: candidates)
        placed = joinParts(placed, setAside: &result.setAside, originals: candidates, marked: marked)
        // Task 55 (review B, I2): the size limit and the tile rule once more, for what was joined.
        placed = placed.filter { entry in
            guard max(entry.candidate.widthMeters, entry.candidate.heightMeters) > HVACDetectionConstants.maximumPlausibleSideMeters else { return true }
            // The joined size, which is why it is set aside.
            result.setAside.append(HVACSetAsideCandidate(candidate: entry.candidate, reason: .tooLarge))
            return false
        }
        placed = setAsideTilesAroundOthers(placed, setAside: &result.setAside, originals: candidates)

        // The one seen more often first; ties go to the id, so the choice never flips.
        let byCount = placed.indices.sorted {
            let a = placed[$0].candidate, b = placed[$1].candidate
            let aMarked = marked.contains(a.id), bMarked = marked.contains(b.id)
            if aMarked != bMarked { return aMarked }
            return a.observationCount != b.observationCount ? a.observationCount > b.observationCount : a.id.uuidString < b.id.uuidString
        }
        var stays: [Int] = []
        var merged = Set<Int>()
        for index in byCount {
            let entry = placed[index]
            let isSameThing = stays.contains { other in
                isSameSurface(entry, placed[other])
                    && simd_distance(entry.candidate.center.simd, placed[other].candidate.center.simd) <= HVACDetectionConstants.sameThingDistanceMeters
            }
            if isSameThing, !marked.contains(entry.candidate.id) { merged.insert(index) } else { stays.append(index) }
        }
        for index in placed.indices {
            if merged.contains(index) {
                // Kept as it was measured.
                let original = candidates.first { $0.id == placed[index].candidate.id } ?? placed[index].candidate
                result.setAside.append(HVACSetAsideCandidate(candidate: original, reason: .sameAsAnother))
            } else {
                result.kept.append(placed[index].candidate)
            }
        }
        // Task b119: a tapped candidate that a join or a tile rule set aside comes back as it was measured.
        let keptIDs = Set(result.kept.map(\.id))
        for item in result.setAside where marked.contains(item.candidate.id) && !keptIDs.contains(item.candidate.id) {
            result.kept.append(candidates.first { $0.id == item.candidate.id } ?? item.candidate)
        }
        result.setAside.removeAll { marked.contains($0.candidate.id) }
        result.behindFurniture = behindFurniture.intersection(result.kept.map(\.id))
        return result
    }

    /// Task 55 (review B, I1): a lay-in square diffuser shows its frame and its core, one inside the
    /// other. A tile without grille structure around a smaller candidate with it is the tile around
    /// a vent and is set aside; a larger one with grille structure is the vent, and what lies inside
    /// it is its part. Two plain ones both stay; the tile loses its points in the score.
    private static func setAsideTilesAroundOthers(
        _ placed: [(candidate: HVACCandidate, surface: HVACRoomSurfaceID?)],
        setAside: inout [HVACSetAsideCandidate],
        originals: [HVACCandidate]
    ) -> [(candidate: HVACCandidate, surface: HVACRoomSurfaceID?)] {
        var tiles = Set<UUID>()
        var parts = Set<UUID>()
        for entry in placed {
            let isCeiling = entry.surface.map { $0 == .ceiling } ?? (entry.candidate.normal.y < -facingCosine)
            guard isCeiling, HVACCeilingTile.hasTileSides(entry.candidate) else { continue }
            let inside = placed.filter { isSameSurface($0, entry) && HVACCeilingTile.contains(entry.candidate, $0.candidate) }
            if hasGrilleStructure(entry.candidate) {
                parts.formUnion(inside.map(\.candidate.id))
            } else if inside.contains(where: { hasGrilleStructure($0.candidate) }) {
                tiles.insert(entry.candidate.id)
            }
        }
        return placed.filter { entry in
            let id = entry.candidate.id
            let reason: HVACCandidateSetAsideReason
            if tiles.contains(id) {
                reason = .ceilingTileAroundAnother
            } else if parts.contains(id) {
                reason = .partOfAnother
            } else {
                return true
            }
            let original = originals.first { $0.id == id } ?? entry.candidate
            setAside.append(HVACSetAsideCandidate(candidate: original, reason: reason))
            return false
        }
    }

    static func hasGrilleStructure(_ candidate: HVACCandidate) -> Bool {
        (candidate.meanGrilleScore.flatMap { $0.isFinite ? $0 : nil } ?? 0) >= HVACDetectionConstants.grilleStructureMinimumScore
    }

    private static func joinParts(
        _ placed: [(candidate: HVACCandidate, surface: HVACRoomSurfaceID?)],
        setAside: inout [HVACSetAsideCandidate],
        originals: [HVACCandidate],
        marked: Set<UUID> = []
    ) -> [(candidate: HVACCandidate, surface: HVACRoomSurfaceID?)] {
        let withParts = placed.indices.compactMap { index in placed[index].candidate.asPart.map { (index: index, part: $0) } }
        guard withParts.count > 1 else { return placed }
        var joined: [Int: HVACCandidate] = [:]
        var parts = Set<Int>()
        // Task 55 (review B, I2): tiles that touch end to end lie in a row like the slat groups of a
        // register. Parts with grille structure join; others only when neither has the size of a
        // tile, and only up to the size limit.
        let candidateOf = { (member: Int) in placed[withParts[member].index].candidate }
        let groups = HVACPartUnion.groups(withParts.map(\.part)) { first, second in
            let a = candidateOf(first), b = candidateOf(second)
            return (hasGrilleStructure(a) && hasGrilleStructure(b))
                || (!HVACCeilingTile.hasTileSides(a) && !HVACCeilingTile.hasTileSides(b))
        }
        for group in groups where group.count > 1 {
            // Only parts on the same surface of the room model belong together.
            var bySurface: [String: [Int]] = [:]
            for member in group {
                let index = withParts[member].index
                bySurface[placed[index].surface.map { "\($0)" } ?? "none", default: []].append(member)
            }
            for members in bySurface.values where members.count > 1 {
                let indices = members.map { withParts[$0].index }
                // Task b119, review finding 6: a part the person tapped is the one that stays, with the union's size.
                guard let keeper = indices.first(where: { marked.contains(placed[$0].candidate.id) })
                    ?? indices.max(by: { isSeenLess(placed[$0].candidate, than: placed[$1].candidate) }) else { continue }
                let union = HVACPartUnion.union(of: members.map { withParts[$0].part })
                guard members.allSatisfy({ hasGrilleStructure(candidateOf($0)) })
                    || union.longSide <= HVACDetectionConstants.maximumPlausibleSideMeters else { continue }
                joined[keeper] = placed[keeper].candidate.taking(union)
                for index in indices where index != keeper { parts.insert(index) }
            }
        }
        var result: [(candidate: HVACCandidate, surface: HVACRoomSurfaceID?)] = []
        for index in placed.indices {
            if parts.contains(index) {
                let original = originals.first { $0.id == placed[index].candidate.id } ?? placed[index].candidate
                setAside.append(HVACSetAsideCandidate(candidate: original, reason: .partOfAnother))
            } else {
                result.append((joined[index] ?? placed[index].candidate, placed[index].surface))
            }
        }
        return result
    }

    private static func isSeenLess(_ a: HVACCandidate, than b: HVACCandidate) -> Bool {
        a.observationCount != b.observationCount ? a.observationCount < b.observationCount : a.id.uuidString > b.id.uuidString
    }

    private static let facingCosine = cos(HVACDetectionConstants.roomSurfaceFacingDegrees * .pi / 180)

    private static func isSameSurface(_ a: (candidate: HVACCandidate, surface: HVACRoomSurfaceID?), _ b: (candidate: HVACCandidate, surface: HVACRoomSurfaceID?)) -> Bool {
        if let first = a.surface, let second = b.surface { return first == second }
        let lengths = simd_length(a.candidate.normal.simd) * simd_length(b.candidate.normal.simd)
        guard lengths > .ulpOfOne else { return false }
        return simd_dot(a.candidate.normal.simd, b.candidate.normal.simd) / lengths >= facingCosine
    }
}
