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
    /// The outline's own label for VoiceOver (task 37).
    public static let possibleLabel = "Possible vent"
    /// Task 58: the X on an outline during the scan, for VoiceOver.
    public static let dismissLabel = "Not a vent"

    public static func highlights(candidates: [HVACCandidate], camera: ViewCamera, marked: [UUID]) -> [VentHighlight] {
        let middle = camera.viewportSize / 2
        let shown: [VentHighlight] = candidates.compactMap { candidate in
            let corners = VentOutlineMeasurement.corners(of: candidate).compactMap(camera.project)
            guard corners.count == 4, let center = camera.project(candidate.center.simd),
                  center.x >= 0, center.y >= 0, center.x <= camera.viewportSize.x, center.y <= camera.viewportSize.y
            else { return nil }
            return VentHighlight(candidateID: candidate.id, screenCorners: corners, center: center, isMarked: marked.contains(candidate.id))
        }
        return Array(shown.sorted { simd_distance($0.center, middle) < simd_distance($1.center, middle) }.prefix(maximumShown))
    }

    /// During the scan: the candidates the app is sure of (task 56, solid) first, then the likely
    /// ones (task 58, dashed, clearer with every sighting), at most `maximumShown` in all. A marked
    /// one stays drawn when it stops being either, so its mark can still be taken back.
    public static func scanHighlights(
        candidates: [HVACCandidate],
        context: RoomSpatialContext,
        scorer: HVACCandidateScorer = HVACCandidateScorer(),
        camera: ViewCamera,
        marked: [UUID]
    ) -> [VentHighlight] {
        var levels: [UUID: HVACConfidenceLevel] = [:]
        for candidate in candidates { levels[candidate.id] = scorer.score(candidate, context: context).level }
        return scanHighlights(
            candidates: candidates,
            isSure: { HVACSureCandidateRule.isSure($0, level: levels[$0.id] ?? .low) },
            level: { levels[$0.id] ?? .low },
            camera: camera,
            marked: marked
        )
    }

    /// The same with the decisions handed in, for tests.
    public static func scanHighlights(
        candidates: [HVACCandidate],
        isSure: (HVACCandidate) -> Bool,
        level: (HVACCandidate) -> HVACConfidenceLevel,
        camera: ViewCamera,
        marked: [UUID]
    ) -> [VentHighlight] {
        let sure = candidates.filter(isSure)
        let sureIDs = Set(sure.map(\.id))
        let likely = candidates.filter { candidate in
            !sureIDs.contains(candidate.id)
                && (HVACLikelyCandidateRule.isLikely(candidate, level: level(candidate)) || marked.contains(candidate.id))
        }
        let sightings = Dictionary(candidates.map { ($0.id, $0.observationCount) }, uniquingKeysWith: { first, _ in first })
        let drawnSure = highlights(candidates: sure, camera: camera, marked: marked)
        let drawnLikely = highlights(candidates: likely, camera: camera, marked: marked).map { highlight -> VentHighlight in
            var copy = highlight
            copy.style = .likely
            copy.opacity = HVACLikelyCandidateRule.opacity(sightings: sightings[highlight.candidateID] ?? 0)
            return copy
        }
        return Array((drawnSure + drawnLikely).prefix(maximumShown))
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

    /// The line on the scan completion screen, nil when nothing was marked.
    /// Task 60, fix round 1: the rows of the marked-vents sheet after the scan, the marked ones of
    /// the list not confirmed yet. A marked candidate is stable from its tap on
    /// (`HVACCandidateTracker.markStable`), so every mark has its row and the sheet agrees with
    /// `completionLine`.
    public static func markedRows(in list: HVACCandidateList, markedIDs: [UUID], confirmedIDs: Set<UUID>) -> [HVACCandidateRow] {
        (list.likely + list.lessLikely).filter { markedIDs.contains($0.id) && !confirmedIDs.contains($0.id) }
    }

    public static func completionLine(markedCount: Int) -> String? {
        switch markedCount {
        case 0: return nil
        case 1: return "You marked 1 vent. Tap to set its type."
        default: return "You marked \(markedCount) vents. Tap to set their type."
        }
    }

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
