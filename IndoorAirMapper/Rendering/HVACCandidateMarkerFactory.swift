import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// A possible HVAC feature drawn as an outlined rectangle of its measured size, lying in its plane,
/// with its number (Task 18). Used by the "Show in Room" 3D view and, ready to wire in, by the live
/// AR annotation screen. Plain entities only: the root is named with the candidate UUID and carries
/// a collision shape and an input target, so a tap on it can be traced back to the candidate.
///
/// The outline is drawn where the tracker measured the rectangle: a candidate is a suggestion, and
/// its position is only as good as the raycasts it came from (spec §26).
@MainActor
enum HVACCandidateMarkerFactory {
    /// A child a 3D view may scale to keep the number readable, same convention as the review markers.
    static let screenScaledName = AnnotationMarkerFactory.screenScaledName
    static let labelName = AnnotationMarkerFactory.labelName
    /// The number plate's parent. A 3D view may move it beside the outline, toward the screen's up.
    static let numberHeadName = "candidateNumber"
    /// Gap between the outline and the number plate, before screen scaling. Includes half the
    /// plate height, so the plate clears the outline also where the view foreshortens it.
    static let numberGapMeters: Float = 0.22

    static let normalColor = UIColor(red: 1.0, green: 0.55, blue: 0.0, alpha: 1)
    static let highlightColor = UIColor(red: 1.0, green: 0.92, blue: 0.0, alpha: 1)
    /// Candidates smaller than this on a side are still drawn at this size, so they can be seen at all.
    static let minimumDrawnSideMeters: Float = 0.05

    /// Nil-free: a candidate whose center or normal cannot form a transform is drawn at the origin
    /// with no outline, so the caller never has to deal with a missing entity. Such candidates are
    /// not listed on the review screen in the first place.
    static func outline(for candidate: HVACCandidate, number: Int, highlighted: Bool) -> Entity {
        let root = Entity()
        root.name = candidate.id.uuidString
        guard let transform = try? SpatialTransform.planeAligned(center: candidate.center.simd, normal: candidate.normal.simd) else {
            return root
        }
        root.transform = Transform(matrix: transform.simdMatrix)

        let width = drawnSide(candidate.widthMeters)
        let height = drawnSide(candidate.heightMeters)
        let color = highlighted ? highlightColor : normalColor
        let bar: Float = highlighted ? 0.025 : 0.012
        let material = RenderStyle.unlit(color)
        // Just in front of the surface (local +Z is the normal, pointing into the room), so the
        // outline is not hidden inside the wall or ceiling it lies on.
        let lift: Float = 0.015
        let edges: [(SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(0, height / 2, lift), SIMD3(width + bar, bar, bar)),
            (SIMD3(0, -height / 2, lift), SIMD3(width + bar, bar, bar)),
            (SIMD3(width / 2, 0, lift), SIMD3(bar, height + bar, bar)),
            (SIMD3(-width / 2, 0, lift), SIMD3(bar, height + bar, bar)),
        ]
        for (position, size) in edges {
            let edge = ModelEntity(mesh: .generateBox(size: size), materials: [material])
            edge.position = position
            root.addChild(edge)
        }
        let fill = ModelEntity(mesh: .generatePlane(width: width, height: height), materials: [RenderStyle.unlit(color, opacity: highlighted ? 0.35 : 0.15)])
        fill.position = SIMD3(0, 0, lift)
        root.addChild(fill)

        // Beside the outline, never on it, so the plate does not hide the candidate: above its top
        // edge by default (in AR); the 3D room view moves it toward the screen's up direction.
        let anchor = Entity()
        anchor.name = numberHeadName
        anchor.position = SIMD3(0, height / 2 + numberGapMeters, lift + 0.05)
        root.addChild(anchor)
        let head = Entity()
        head.name = screenScaledName
        anchor.addChild(head)
        let label = RenderStyle.label("\(number)", textHeight: highlighted ? 0.14 : 0.1)
        head.addChild(label)

        let shape = ShapeResource.generateBox(size: SIMD3(max(width, 0.1), max(height, 0.1), 0.08)).offsetBy(translation: SIMD3(0, 0, lift))
        root.components.set(CollisionComponent(shapes: [shape]))
        root.components.set(InputTargetComponent())
        return root
    }

    /// The candidate UUID of a tapped entity or one of its parents, nil when it is not a candidate.
    static func candidateID(of entity: Entity?, among ids: Set<UUID>) -> UUID? {
        var current = entity
        while let entity = current {
            if let id = UUID(uuidString: entity.name), ids.contains(id) { return id }
            current = entity.parent
        }
        return nil
    }

    /// Where the number plate goes so it sits just outside the outline in the direction `up`
    /// (in the root's local plane), `gap` beyond the edge. Rectangle centered on the origin.
    static func numberPosition(halfWidth: Float, halfHeight: Float, up: SIMD2<Float>, gap: Float) -> SIMD2<Float> {
        let length = simd_length(up)
        let direction = length > 1e-4 ? up / length : SIMD2<Float>(0, 1)
        let toEdgeX = abs(direction.x) > 1e-4 ? halfWidth / abs(direction.x) : .infinity
        let toEdgeY = abs(direction.y) > 1e-4 ? halfHeight / abs(direction.y) : .infinity
        return direction * (min(toEdgeX, toEdgeY) + gap)
    }

    static func drawnHalfExtents(of candidate: HVACCandidate) -> SIMD2<Float> {
        SIMD2(drawnSide(candidate.widthMeters), drawnSide(candidate.heightMeters)) / 2
    }

    private static func drawnSide(_ side: Float) -> Float {
        side.isFinite ? max(side, minimumDrawnSideMeters) : minimumDrawnSideMeters
    }
}
