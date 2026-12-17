import Foundation
import simd

/// Task 58: how an outline is drawn during the scan.
public enum VentHighlightStyle: String, Equatable, Sendable {
    /// The thin solid outline of task 56.
    case sure
    /// Dashed, its opacity growing with the sightings.
    case likely
}

/// One candidate drawn as a light outline in the camera picture (task 37, the owner's idea).
public struct VentHighlight: Equatable, Sendable {
    public var candidateID: UUID
    /// Top left, top right, bottom right, bottom left, in the view's points.
    public var screenCorners: [SIMD2<Float>]
    /// Where the candidate's center shows up.
    public var center: SIMD2<Float>
    /// Tapped once: drawn solid with "Marked as a vent".
    public var isMarked: Bool
    /// Task 58, during the scan only. The annotation screen draws every outline the same way.
    public var style: VentHighlightStyle = .sure
    /// Task 58: 1 for a sure one, `HVACLikelyCandidateRule.opacity` for a likely one.
    public var opacity: Double = 1

    public init(candidateID: UUID, screenCorners: [SIMD2<Float>], center: SIMD2<Float>, isMarked: Bool, style: VentHighlightStyle = .sure, opacity: Double = 1) {
        self.candidateID = candidateID
        self.screenCorners = screenCorners
        self.center = center
        self.isMarked = isMarked
        self.style = style
        self.opacity = opacity
    }
}

/// Which candidates are drawn in the camera picture, and where. The picture stays calm: at most
/// six outlines (four until task 58), the ones nearest the middle of the picture first, and only candidates whose
/// center is in the picture and whose four corners are in front of the camera. The caller passes
/// only candidates that pass the rules of task 36.
public enum VentHighlightPlanner {
    public static let maximumShown = 6
    public static let markedLabel = "Marked as a vent"
    /// The outline's own label for VoiceOver (task 37). Audit ANNO-12: the list's name, the owner's word since task b107
    /// ("found" read as certain, and "possible" alone on one outline would read as a level of that one).
    public static let possibleLabel = "One of the " + HVACCandidateText.title
    /// Task 58: the X on an outline during the scan, for VoiceOver.
    public static let dismissLabel = "Not a vent"

    /// Audit PIPE-7: the candidates the camera screen may outline, by the scan's rule of build 96 (task 85): what the vent
    /// model saw at least twice (or, in an older file, what looks like a vent), and every candidate that was tapped.
    /// Review of task 96, L4: and every candidate brought back (`broughtBack` on it, or `broughtBack` handed in), as the
    /// list offers it (`HVACCandidateOffer`).
    public static func outlinable(_ candidates: [HVACCandidate], marked: [UUID], broughtBack: Set<UUID> = []) -> [HVACCandidate] {
        candidates.filter {
            marked.contains($0.id) || broughtBack.contains($0.id) || $0.broughtBack == true || HVACLikelyCandidateRule.looksLikeEnough($0)
        }
    }

    /// Where a candidate's outline would show: its four corners, all in front of the camera, and its middle, which must
    /// lie in the picture. Nil when no outline can be drawn for it from this camera.
    public static func screenPlace(of candidate: HVACCandidate, camera: ViewCamera) -> (corners: [SIMD2<Float>], center: SIMD2<Float>)? {
        let corners = VentOutlineMeasurement.corners(of: candidate).compactMap(camera.project)
        guard corners.count == 4, let center = camera.project(candidate.center.simd),
              center.x >= 0, center.y >= 0, center.x <= camera.viewportSize.x, center.y <= camera.viewportSize.y
        else { return nil }
        return (corners, center)
    }

    /// Task 130, review 1: true when this camera could draw the candidate's outline (`screenPlace`).
    public static func isDrawable(_ candidate: HVACCandidate, camera: ViewCamera) -> Bool {
        screenPlace(of: candidate, camera: camera) != nil
    }

    /// Task 130, review 1: the scan's outlines show only while the vent search runs for the room being scanned. On a
    /// Scan Again it starts again only once the new capture has room data; until then the room's memory still holds
    /// the capture before, whose places mean nothing in the new session.
    public static func scanOutlinesMayShow(searchIsRunning: Bool, searchRoomID: UUID?, roomID: UUID) -> Bool {
        searchIsRunning && searchRoomID == roomID
    }

    /// Review of task 115, S2: one in `broughtUp` comes before the others in the distance cut, so it is never left out;
    /// review 2, minor 3: a marked one before it, so a marked one stays drawn and its mark can be taken back.
    public static func highlights(candidates: [HVACCandidate], camera: ViewCamera, marked: [UUID], broughtUp: Set<UUID> = []) -> [VentHighlight] {
        let middle = camera.viewportSize / 2
        let shown: [VentHighlight] = candidates.compactMap { candidate in
            guard let place = screenPlace(of: candidate, camera: camera) else { return nil }
            return VentHighlight(candidateID: candidate.id, screenCorners: place.corners, center: place.center, isMarked: marked.contains(candidate.id))
        }
        return Array(shown.sorted { a, b in
            let am = marked.contains(a.candidateID), bm = marked.contains(b.candidateID)
            if am != bm { return am }
            let aUp = broughtUp.contains(a.candidateID), bUp = broughtUp.contains(b.candidateID)
            if aUp != bUp { return aUp }
            return simd_distance(a.center, middle) < simd_distance(b.center, middle)
        }.prefix(maximumShown))
    }

    /// During the scan: the candidates the app is sure of (task 56, solid) first, then the likely
    /// ones (task 58, dashed, clearer with every sighting), at most `maximumShown` in all. A marked
    /// one stays drawn when it stops being either, so its mark can still be taken back. Task 115: one
    /// in `broughtUp` (taps again and again on its spot, `ScanTapBringUpRule`) is drawn as a likely
    /// one, fully, whatever the rules say, so one more tap keeps it.
    public static func scanHighlights(
        candidates: [HVACCandidate],
        context: RoomSpatialContext,
        scorer: HVACCandidateScorer = HVACCandidateScorer(),
        camera: ViewCamera,
        marked: [UUID],
        broughtUp: Set<UUID> = []
    ) -> [VentHighlight] {
        var levels: [UUID: HVACConfidenceLevel] = [:]
        for candidate in candidates { levels[candidate.id] = scorer.score(candidate, context: context).level }
        return scanHighlights(
            candidates: candidates,
            isSure: { HVACSureCandidateRule.isSure($0, level: levels[$0.id] ?? .low) },
            level: { levels[$0.id] ?? .low },
            camera: camera,
            marked: marked,
            broughtUp: broughtUp
        )
    }

    /// The same with the decisions handed in, for tests.
    public static func scanHighlights(
        candidates: [HVACCandidate],
        isSure: (HVACCandidate) -> Bool,
        level: (HVACCandidate) -> HVACConfidenceLevel,
        camera: ViewCamera,
        marked: [UUID],
        broughtUp: Set<UUID> = []
    ) -> [VentHighlight] {
        let sure = candidates.filter(isSure)
        let sureIDs = Set(sure.map(\.id))
        let likely = candidates.filter { candidate in
            !sureIDs.contains(candidate.id)
                && (HVACLikelyCandidateRule.isLikely(candidate, level: level(candidate)) || marked.contains(candidate.id)
                    || broughtUp.contains(candidate.id))
        }
        let sightings = Dictionary(candidates.map { ($0.id, $0.observationCount) }, uniquingKeysWith: { first, _ in first })
        let drawnSure = highlights(candidates: sure, camera: camera, marked: marked, broughtUp: broughtUp)
        let drawnLikely = highlights(candidates: likely, camera: camera, marked: marked, broughtUp: broughtUp).map { highlight -> VentHighlight in
            var copy = highlight
            copy.style = .likely
            // Task 115: one that taps brought up is drawn fully: the person asked for it.
            copy.opacity = broughtUp.contains(highlight.candidateID) ? 1 : HVACLikelyCandidateRule.opacity(sightings: sightings[highlight.candidateID] ?? 0)
            return copy
        }
        let kept = oneOutlinePerSpot(drawnSure + drawnLikely, candidates: candidates, marked: marked, broughtUp: broughtUp)
        return capped(kept, marked: Set(marked), broughtUp: broughtUp)
    }

    /// Review of task 115, S2, and review 2, minor 3: at most `maximumShown`, the marked ones first, then the brought-up
    /// ones, then the rest in the order they came; the kept ones stay in that order.
    static func capped(_ highlights: [VentHighlight], marked: Set<UUID>, broughtUp: Set<UUID>) -> [VentHighlight] {
        guard highlights.count > maximumShown else { return highlights }
        let first = highlights.indices.filter { marked.contains(highlights[$0].candidateID) }
        let second = highlights.indices.filter { !marked.contains(highlights[$0].candidateID) && broughtUp.contains(highlights[$0].candidateID) }
        let others = highlights.indices.filter { !marked.contains(highlights[$0].candidateID) && !broughtUp.contains(highlights[$0].candidateID) }
        let chosen = Set((first + second + others).prefix(maximumShown))
        return highlights.indices.filter { chosen.contains($0) }.map { highlights[$0] }
    }

    /// Task 82 (the owner, 2026-11-24: "prevent overlapping boundary boxes, just show one"): outlines on the same spot in
    /// the picture are drawn once. Kept first: a marked one, then a sure one before a likely one, then the bigger one
    /// (the whole vent rather than a slat of it). The kept ones stay in the order they came in.
    /// Review of task 115, S2: one brought up by taps comes right after a marked one.
    static func oneOutlinePerSpot(_ highlights: [VentHighlight], candidates: [HVACCandidate], marked: [UUID], broughtUp: Set<UUID> = []) -> [VentHighlight] {
        func area(_ h: VentHighlight) -> Float { boundingBox(h.screenCorners).area }
        let ranked = highlights.enumerated().sorted { a, b in
            let am = marked.contains(a.element.candidateID), bm = marked.contains(b.element.candidateID)
            if am != bm { return am }
            let aUp = broughtUp.contains(a.element.candidateID), bUp = broughtUp.contains(b.element.candidateID)
            if aUp != bUp { return aUp }
            let asure = a.element.style == .sure, bsure = b.element.style == .sure
            if asure != bsure { return asure }
            if area(a.element) != area(b.element) { return area(a.element) > area(b.element) }
            return a.offset < b.offset
        }
        var kept: [(offset: Int, element: VentHighlight)] = []
        for item in ranked where !kept.contains(where: { coversTheSameSpot($0.element.screenCorners, item.element.screenCorners) }) {
            kept.append(item)
        }
        return kept.sorted { $0.offset < $1.offset }.map(\.element)
    }

    /// True when at least half of the smaller outline's box lies under the other one.
    static func coversTheSameSpot(_ a: [SIMD2<Float>], _ b: [SIMD2<Float>]) -> Bool {
        let boxA = boundingBox(a), boxB = boundingBox(b)
        let width = min(boxA.maxX, boxB.maxX) - max(boxA.minX, boxB.minX)
        let height = min(boxA.maxY, boxB.maxY) - max(boxA.minY, boxB.minY)
        guard width > 0, height > 0 else { return false }
        let smaller = min(boxA.area, boxB.area)
        return smaller > 0 && width * height >= 0.5 * smaller
    }

    private static func boundingBox(_ corners: [SIMD2<Float>]) -> (minX: Float, minY: Float, maxX: Float, maxY: Float, area: Float) {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0, minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        return (minX, minY, maxX, maxY, (maxX - minX) * (maxY - minY))
    }

    /// The outline under a tap, the nearest one when outlines overlap.
    public static func highlight(at point: SIMD2<Float>, in highlights: [VentHighlight]) -> VentHighlight? {
        highlights
            .filter { contains($0.screenCorners, point) }
            .min { simd_distance($0.center, point) < simd_distance($1.center, point) }
    }

    /// A tap marks a candidate; a second tap takes the mark back.
    public static func toggled(_ marked: [UUID], _ id: UUID) -> [UUID] {
        marked.contains(id) ? marked.filter { $0 != id } : marked + [id]
    }

    // Task 66: the completion line "You marked N vents" and the marked-vents sheet are gone. A
    // mark is stored at once (`HVACScanMarks`) and the list opens with "Marked during the scan".

    /// Convex quadrilateral, either winding.
    static func contains(_ corners: [SIMD2<Float>], _ point: SIMD2<Float>) -> Bool {
        guard corners.count == 4 else { return false }
        var sign: Float = 0
        for index in 0..<4 {
            let a = corners[index], b = corners[(index + 1) % 4]
            let cross = (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
            if cross == 0 { continue }
            if sign == 0 { sign = cross > 0 ? 1 : -1 } else if (cross > 0) != (sign > 0) { return false }
        }
        return true
    }
}
