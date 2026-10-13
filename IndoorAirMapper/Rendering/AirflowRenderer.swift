import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Draws an Estimated Air Movement estimate for the review scene. Everything that decides what is
/// drawn (seeds, directions, counts, thinning) lives in the package; this only turns arrows and
/// pathways into meshes, and never labels them with a number (spec §66, §67).
///
/// Each pathway is one mesh, one entity, so a room at More detail stays smooth: the old drawing used
/// one entity per segment and per arrow head.
@MainActor
enum AirflowRenderer {
    private static let arrowLengthMeters: Float = 0.5
    private static let arrowShaftRadius: Float = 0.014
    private static let arrowHeadHeight: Float = 0.12
    private static let arrowHeadRadius: Float = 0.04
    private static let pathwayRadius: Float = 0.008
    private static let pathwayHeadHeight: Float = 0.08
    private static let pathwayHeadRadius: Float = 0.028
    /// Streamlines are sampled every 0.1 m. Every second point still reads as a smooth curve.
    private static let pathwayPointStride = 2
    /// Arrow heads sit at this regular spacing along a pathway, and one at its end.
    private static let pathwayHeadSpacingMeters: Float = 0.6
    /// The air stream is drawn solid; general drift lighter and dashed, so it never reads like a stream.
    private static let driftOpacity: Float = 0.45
    private static let driftDashMeters: Float = 0.18
    private static let driftGapMeters: Float = 0.12
    private static let streamMaterial: UInt32 = 0
    private static let driftMaterial: UInt32 = 1
    /// The room-wide direction arrows: all one muted color, so they sit behind the pathways in the picture.
    private static let gridArrow = UIColor(red: 0.55, green: 0.78, blue: 0.80, alpha: 1)
    private static let gridArrowOpacity: Float = 0.8
    private static let gridArrowShaftRadius: Float = 0.006
    private static let gridArrowHeadHeight: Float = 0.07
    private static let gridArrowHeadRadius: Float = 0.022
    /// "Not estimated here": a small square of light dots on the floor at each marked grid point.
    private static let notEstimatedColor = UIColor(white: 0.55, alpha: 1)
    private static let notEstimatedOpacity: Float = 0.5
    private static let notEstimatedDotRadius: Float = 0.018
    private static let notEstimatedDotSpacing: Float = 0.12
    /// The dotted ring around a return or exhaust (task 50).
    private static let drawRingDotRadius: Float = 0.012
    private static let drawRingDotSpacing: Float = 0.08
    private static let drawRingOpacity: Float = 0.8
    /// Even a small ring is drawn with this many dots, so it reads as a ring.
    private static let drawRingMinimumDots = 12
    /// A hair in front of the grille's surface, so the dots are not hidden in the wall or ceiling.
    private static let drawRingLiftMeters: Float = 0.01

    static func entities(for estimate: AirflowEstimate) -> [Entity] {
        var entities: [Entity] = []
        let arrowMaterials: [any RealityKit.Material] = [RenderStyle.unlit(RenderStyle.airflow)]
        for arrow in estimate.arrows {
            let origin = arrow.origin.simd
            let direction = arrow.direction.simd
            guard simd_length(direction) > 1e-4, isFinite(origin) else { continue }
            // Intake arrows carry their own short length so they end just short of the grille.
            let length = arrow.lengthMeters.map { min(max($0, 0.05), arrowLengthMeters) } ?? arrowLengthMeters
            let headHeight = min(arrowHeadHeight, length * 0.4)
            let tip = origin + simd_normalize(direction) * length
            var builder = AirflowMeshBuilder()
            builder.addTube(through: [origin, tip - simd_normalize(direction) * headHeight], radius: arrowShaftRadius) { _ in 0 }
            builder.addCone(tip: tip, direction: direction, height: headHeight, radius: min(arrowHeadRadius, headHeight / 2), material: 0)
            guard let entity = builder.modelEntity(materials: arrowMaterials) else { continue }
            entity.name = "arrow-\(arrow.hvacID.uuidString)"
            entities.append(entity)
        }

        let materials = pathwayMaterials(RenderStyle.airflow)
        let fanMaterials: [any RealityKit.Material] = AirflowFanDrawing.stepOpacities.map { RenderStyle.unlit(RenderStyle.airflow, opacity: $0) }
        for streamline in estimate.streamlines {
            guard sampled(streamline.points.map(\.simd)).count >= 2 else { continue }
            // Task 50 and 74: the lines of the fan and jet pictures fade with distance. An estimate written before
            // task 50 keeps its own look, a solid stream and a dashed drift.
            let drawn = estimate.fadesWithDistance ? fanEntity(streamline, materials: fanMaterials) : pathwayEntity(streamline, materials: materials)
            guard let entity = drawn else { continue }
            entity.name = "streamline-\(streamline.sourceHVACID.uuidString)"
            entities.append(entity)
        }
        if let position = estimate.roomAirMixedLabelPosition?.simd, isFinite(position) {
            // Task 50: once, on free floor away from every vent, the short words "Room air: mixed", drawn like a
            // vent's label: the same size, screen scaled, on top. The full sentence is in the legend. The label keeps
            // its own name, so the review turns it to face the screen like every other label.
            let holder = Entity()
            holder.name = "roomAirMixed"
            holder.position = position
            let scaled = Entity()
            scaled.name = AnnotationMarkerFactory.screenScaledName
            scaled.addChild(RenderStyle.label(ReviewAirflowText.roomAirMixedPictureLabel, drawsOnTop: true))
            holder.addChild(scaled)
            entities.append(holder)
        }
        if let rings = estimate.drawRings, let entity = drawRingEntity(rings) {
            entity.name = "drawRings"
            entities.append(entity)
        }
        if let marks = estimate.notEstimatedMarks, let entity = notEstimatedEntity(marks) {
            entity.name = "notEstimated"
            entities.append(entity)
        }
        if let gridArrows = estimate.gridArrows, let entity = gridArrowEntity(gridArrows) {
            entity.name = "gridArrows"
            entities.append(entity)
        }
        return entities
    }

    /// Task 50: every return's and exhaust's dotted ring in one mesh, in the grille's own plane, so its short
    /// draw reads as "only from this close".
    private static func drawRingEntity(_ rings: [AirflowDrawRing]) -> ModelEntity? {
        var builder = AirflowMeshBuilder()
        for ring in rings where isFinite(ring.center.simd) && ring.radiusMeters.isFinite && ring.radiusMeters > 0 {
            let normal = ring.normal.simd
            guard simd_length(normal) > 1e-4 else { continue }
            let unit = simd_normalize(normal)
            let reference = abs(unit.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            let u = simd_normalize(simd_cross(unit, reference))
            let v = simd_cross(unit, u)
            let count = max(drawRingMinimumDots, Int((2 * .pi * ring.radiusMeters / drawRingDotSpacing).rounded()))
            for index in 0..<count {
                let angle = 2 * Float.pi * Float(index) / Float(count)
                let center = ring.center.simd + unit * drawRingLiftMeters + ring.radiusMeters * (cos(angle) * u + sin(angle) * v)
                builder.addDot(center: center, facing: unit, radius: drawRingDotRadius, material: 0)
            }
        }
        return builder.modelEntity(materials: [RenderStyle.unlit(RenderStyle.airflow, opacity: drawRingOpacity)])
    }

    /// All marks in one mesh, each a three by three patch of dots, so it reads as "nothing drawn here on purpose".
    private static func notEstimatedEntity(_ marks: [CodableVector3]) -> ModelEntity? {
        var builder = AirflowMeshBuilder()
        for mark in marks where isFinite(mark.simd) {
            for i in -1...1 {
                for k in -1...1 {
                    let offset = SIMD3<Float>(Float(i), 0, Float(k)) * notEstimatedDotSpacing
                    builder.addFloorDot(center: mark.simd + offset, radius: notEstimatedDotRadius, material: 0)
                }
            }
        }
        return builder.modelEntity(materials: [RenderStyle.unlit(notEstimatedColor, opacity: notEstimatedOpacity)])
    }

    /// Every direction arrow in one mesh: the layer can hold a hundred or more, and each has the same
    /// length from the package, so only its direction differs.
    private static func gridArrowEntity(_ arrows: [AirflowGridArrow]) -> ModelEntity? {
        var builder = AirflowMeshBuilder()
        let length = AirflowConstants.directionArrowLengthMeters
        for arrow in arrows {
            let origin = arrow.origin.simd
            let direction = arrow.direction.simd
            guard isFinite(origin), simd_length(direction) > 1e-4 else { continue }
            let unit = simd_normalize(direction)
            let tip = origin + unit * length
            builder.addTube(through: [origin, tip - unit * gridArrowHeadHeight], radius: gridArrowShaftRadius) { _ in 0 }
            builder.addCone(tip: tip, direction: unit, height: gridArrowHeadHeight, radius: gridArrowHeadRadius, material: 0)
        }
        return builder.modelEntity(materials: [RenderStyle.unlit(gridArrow, opacity: gridArrowOpacity)])
    }

    /// The pathways the scene actually draws: those with at least two distinct finite points.
    static func drawnPathwayCount(_ estimate: AirflowEstimate) -> Int {
        estimate.streamlines.filter { sampled($0.points.map(\.simd)).count >= 2 }.count
    }

    private static func pathwayMaterials(_ color: UIColor) -> [any RealityKit.Material] {
        [RenderStyle.unlit(color), RenderStyle.unlit(color, opacity: driftOpacity)]
    }

    /// One mesh for the whole pathway: a solid tube for the air stream, then dashes for general drift, with
    /// arrow heads at a regular spacing so the direction reads from anywhere along it.
    private static func pathwayEntity(_ streamline: AirflowStreamline, materials: [any RealityKit.Material]) -> ModelEntity? {
        let all = streamline.points.map(\.simd)
        let split = min(max(streamline.driftStartIndex ?? all.count, 0), all.count)
        let stream = sampled(Array(all[..<min(all.count, split + 1)]))
        let drift = split < all.count ? sampled(Array(all[split...])) : []
        var builder = AirflowMeshBuilder()
        if stream.count >= 2 {
            builder.addTube(through: stream, radius: pathwayRadius) { _ in streamMaterial }
        }
        for dash in dashes(along: drift) where dash.count >= 2 {
            builder.addTube(through: dash, radius: pathwayRadius) { _ in driftMaterial }
        }
        var headOffset: Float = 0
        for (part, material) in [(stream, streamMaterial), (drift, driftMaterial)] where part.count >= 2 {
            headOffset = addHeads(along: part, startingAfter: headOffset, material: material, to: &builder)
        }
        let whole = stream + drift.dropFirst()
        if whole.count >= 2 {
            let last = whole[whole.count - 1]
            builder.addCone(tip: last, direction: last - whole[whole.count - 2], height: pathwayHeadHeight, radius: pathwayHeadRadius, material: drift.count >= 2 ? driftMaterial : streamMaterial)
        }
        return builder.modelEntity(materials: materials)
    }

    /// One jet line (task 50, task 74): a tube that grows lighter and thinner in steps over the line's upper throw
    /// (`throwLengthMeters`; its own length in a file without one), so a line stopped early by a wall is drawn as
    /// far along its fade as it got. Arrow heads along the line show the direction; none at the end, which the
    /// line does not claim.
    private static func fanEntity(_ streamline: AirflowStreamline, materials: [any RealityKit.Material]) -> ModelEntity? {
        let points = sampled(streamline.points.map(\.simd))
        guard points.count >= 2 else { return nil }
        var along: [Float] = [0]
        for index in 1..<points.count { along.append(along[index - 1] + simd_distance(points[index - 1], points[index])) }
        guard let total = along.last, total > 0 else { return nil }
        let throwLength = streamline.throwLengthMeters.map { $0.isFinite && $0 > 0 ? max($0, total) : total } ?? total
        func step(atMeters distance: Float) -> Int {
            AirflowFanDrawing.step(atShare: AirflowFanDrawing.share(atMeters: distance, throwLength: throwLength))
        }
        func radius(ofStep step: Int) -> Float {
            pathwayRadius * AirflowFanDrawing.widthShare(atShare: AirflowFanDrawing.share(ofStep: step))
        }
        var builder = AirflowMeshBuilder()
        // One tube per run of segments in the same step, each with that step's width and material.
        var runStart = 0
        var runStep = step(atMeters: (along[0] + along[1]) / 2)
        for segment in 1..<points.count {
            let segmentStep = segment + 1 < points.count ? step(atMeters: (along[segment] + along[segment + 1]) / 2) : runStep
            if segmentStep != runStep || segment + 1 == points.count {
                let piece = Array(points[runStart...segment])
                builder.addTube(through: piece, radius: radius(ofStep: runStep)) { _ in UInt32(runStep) }
                runStart = segment
                runStep = segmentStep
            }
        }
        for distance in AirflowFanDrawing.arrowHeadDistances(lineLength: total) {
            guard let segment = along.indices.dropFirst().first(where: { along[$0] >= distance }) else { continue }
            let a = points[segment - 1]
            let b = points[segment]
            let span = along[segment] - along[segment - 1]
            let tip = span > 0 ? a + (b - a) * ((distance - along[segment - 1]) / span) : b
            let headStep = step(atMeters: distance)
            let scale = AirflowFanDrawing.widthShare(atShare: AirflowFanDrawing.share(ofStep: headStep))
            builder.addCone(tip: tip, direction: b - a, height: pathwayHeadHeight * scale, radius: pathwayHeadRadius * scale, material: UInt32(headStep))
        }
        return builder.modelEntity(materials: materials)
    }

    /// Heads every `pathwayHeadSpacingMeters` along `points`, continuing the spacing from the previous part.
    /// Returns how far past the last head this part ended, for the next part.
    private static func addHeads(along points: [SIMD3<Float>], startingAfter carried: Float, material: UInt32, to builder: inout AirflowMeshBuilder) -> Float {
        var sinceHead = carried
        for index in 1..<points.count {
            let segment = points[index] - points[index - 1]
            let length = simd_length(segment)
            var position: Float = 0
            while sinceHead + (length - position) >= pathwayHeadSpacingMeters {
                position += pathwayHeadSpacingMeters - sinceHead
                sinceHead = 0
                builder.addCone(tip: points[index - 1] + segment * (position / length), direction: segment, height: pathwayHeadHeight, radius: pathwayHeadRadius, material: material)
            }
            sinceHead += length - position
        }
        return sinceHead
    }

    /// The pieces of `points` that are drawn as dashes: `driftDashMeters` on, `driftGapMeters` off.
    private static func dashes(along points: [SIMD3<Float>]) -> [[SIMD3<Float>]] {
        guard points.count >= 2 else { return [] }
        var pieces: [[SIMD3<Float>]] = []
        var current: [SIMD3<Float>] = [points[0]]
        var isDash = true
        var left = driftDashMeters
        for index in 1..<points.count {
            var start = points[index - 1]
            let end = points[index]
            var remaining = simd_distance(start, end)
            while remaining > 1e-4 {
                let step = min(left, remaining)
                let point = start + (end - start) * (step / remaining)
                if isDash { current.append(point) }
                remaining -= step
                left -= step
                start = point
                if left <= 1e-4 {
                    if isDash { pieces.append(current) }
                    isDash.toggle()
                    left = isDash ? driftDashMeters : driftGapMeters
                    current = [point]
                }
            }
        }
        if isDash, current.count >= 2 { pieces.append(current) }
        return pieces
    }

    private static func sampled(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let finite = points.filter(isFinite)
        guard let last = finite.last else { return [] }
        var result = stride(from: 0, to: finite.count, by: pathwayPointStride).map { finite[$0] }
        if result.last != last { result.append(last) }
        // Repeated points have no direction to draw between them.
        var distinct: [SIMD3<Float>] = []
        for point in result where distinct.last.map({ simd_distance($0, point) > 1e-4 }) ?? true {
            distinct.append(point)
        }
        return distinct
    }

    private static func isFinite(_ point: SIMD3<Float>) -> Bool {
        point.x.isFinite && point.y.isFinite && point.z.isFinite
    }
}
