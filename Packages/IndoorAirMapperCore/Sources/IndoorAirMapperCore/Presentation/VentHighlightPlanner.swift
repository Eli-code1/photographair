import Foundation
import simd

/// One candidate drawn as a light outline in the camera picture (task 37, the owner's idea).
public struct VentHighlight: Equatable, Sendable {
    public var candidateID: UUID
    /// Top left, top right, bottom right, bottom left, in the view's points.
    public var screenCorners: [SIMD2<Float>]
    /// Where the candidate's center shows up.
    public var center: SIMD2<Float>
    /// Tapped once: drawn solid with "Marked as a vent".
    public var isMarked: Bool
}

/// Which candidates are drawn in the camera picture, and where. The picture stays calm: at most
/// four outlines, the ones nearest the middle of the picture first, and only candidates whose
/// center is in the picture and whose four corners are in front of the camera. The caller passes
/// only candidates that pass the rules of task 36.
public enum VentHighlightPlanner {
    public static let maximumShown = 4
    public static let markedLabel = "Marked as a vent"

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

    /// Task 56, during the scan: only the candidates the app is sure of (`HVACSureCandidateRule`).
    /// A marked one stays drawn when it stops being sure, so its mark can still be taken back.
    public static func sureHighlights(
        candidates: [HVACCandidate],
        context: RoomSpatialContext,
        scorer: HVACCandidateScorer = HVACCandidateScorer(),
        camera: ViewCamera,
        marked: [UUID]
    ) -> [VentHighlight] {
        let sure = Set(HVACSureCandidateRule.sure(candidates, context: context, scorer: scorer).map(\.id))
        let drawn = candidates.filter { sure.contains($0.id) || marked.contains($0.id) }
        return highlights(candidates: drawn, camera: camera, marked: marked)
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
