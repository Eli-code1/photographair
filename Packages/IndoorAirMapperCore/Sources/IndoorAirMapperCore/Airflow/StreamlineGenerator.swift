import Foundation
import simd

/// Readable estimated pathways (spec §66), since task 50 a fan of short lines per supply: one line per throw at
/// the Less detail level, the whole fan at Normal and More.
///
/// A line leaves the vent's face along its seed direction in fixed steps and ends where its throw length is used
/// up, or earlier at a wall, the floor, or large furniture. Along a ceiling it follows the ceiling to the wall.
/// It is never led to a return or exhaust, and it never bends toward one: a return draws air only from about one
/// grille width. Point spacing says nothing about how fast air moves. It is a path, never a speed.
public enum StreamlineGenerator {
    /// Empty when there is no usable geometry, because without walls a pathway would run through them (spec §64).
    public static func streamlines(input: AirflowInput, estimator: QualitativeAirflowEstimator) -> [AirflowStreamline] {
        pathways(input: input, estimator: estimator).drawn
    }

    /// Everything traced, and what of it is drawn. Notes about a vent are made from `traced`, so leaving a
    /// pathway out for readability never makes a vent look blocked.
    struct Pathways {
        var traced: [AirflowStreamline] = []
        var drawn: [AirflowStreamline] = []
    }

    static func pathways(input: AirflowInput, estimator: QualitativeAirflowEstimator) -> Pathways {
        let input = AirflowVentPlacement.placed(input).input
        guard let space = estimator.field(for: input).space else { return Pathways() }
        var result = Pathways()
        var groups: [[AirflowStreamline]] = []
        for vent in input.hvac {
            var seeds = AirflowPathwaySeeds.supplySeeds(for: vent, perThrow: input.settings.detail == .less ? 1 : nil)
            if let into = AirflowWallFootRegister.intoRoom(for: vent, space: space) {
                seeds = AirflowWallFootRegister.bent(seeds, into: into)
            }
            let ignored = space.obstacles(containingAnyOf: [vent.transform.position], tolerance: AirflowConstants.ventInsideObjectToleranceMeters)
            let length = throwLengthMeters(of: vent)
            let traced = seeds.compactMap { trace(from: $0, of: vent, length: length, space: space, ignoring: ignored) }
            result.traced += traced
            // Longest first, so dropping copies and thinning keep the most telling line of the vent.
            if !traced.isEmpty { groups.append(AirflowPathwaySpread.spread(AirflowPathwaySelection.ranked(traced))) }
        }
        result.drawn = AirflowPathwaySelection.thinned(groups, toAtMost: AirflowConstants.maximumPathwaysPerRoom)
        return result
    }

    /// How long a supply's fan lines are: `throwLengthPerLongerSide` times the longer side of the vent, within
    /// `throwLengthRangeMeters`; the shortest when the size is not known. A choice for the picture, not a throw.
    static func throwLengthMeters(of vent: HVACAnnotation) -> Float {
        let range = AirflowConstants.throwLengthRangeMeters
        guard let longer = [vent.widthMeters, vent.heightMeters].compactMap(AirflowVentFace.length).max() else { return range.lowerBound }
        return min(max(longer * AirflowConstants.throwLengthPerLongerSide, range.lowerBound), range.upperBound)
    }

    /// The seed point counts toward the limit.
    static var maximumPointCount: Int {
        Int((AirflowConstants.throwLengthRangeMeters.upperBound / AirflowConstants.streamlineStepMeters).rounded(.up)) + 2
    }

    /// One fan line. A vent inside a piece of furniture's box (a floor register under a sofa) sees that furniture
    /// removed until its air has left the box, because RoomPlan's one box per object is not proof of a solid there.
    /// Nil when the line cannot start: a supply aimed into its own wall, or placed outside the scanned room.
    static func trace(from seed: AirflowPathwaySeed, of vent: HVACAnnotation, length: Float, space room: AirflowSpace, ignoring ignored: Set<Int>) -> AirflowStreamline? {
        var space = ignored.isEmpty ? room : room.ignoring(ignored)
        var isIgnoringFurniture = !ignored.isEmpty
        // The line starts on the face, a hair into the room, so a throw that heads into the ceiling it hangs on
        // turns along that ceiling from the first step.
        let face = AirflowVentFace(vent)
        let start = seed.facePoint + face.normal * AirflowConstants.fanStartStandoffMeters
        // The way out is checked from the vent's center: a detected face is often tilted a few degrees against the
        // simplified room model, so the edge of a floor register can dip below the model's floor while its air rises.
        guard space.isUsable(start),
              space.trace(from: vent.transform.position, to: start, ignoringFirstMeters: AirflowConstants.mountingSurfaceToleranceMeters) == .clear
        else {
            AppLog.airflow.debug("Skipped a fan line whose start is not in usable room space")
            return nil
        }
        var points = [start]
        var current = start
        var direction = seed.direction
        var travelled: Float = 0
        // A line along the ceiling stops bending: it follows the ceiling from there.
        var bend = seed.bend
        func finish(_ termination: StreamlineTermination) -> AirflowStreamline? {
            // A line that is stopped at once (a supply aimed into its own wall) says nothing, and is not drawn.
            guard travelled >= AirflowConstants.fanMinimumLineMeters else { return nil }
            return AirflowStreamline(sourceHVACID: seed.hvacID, points: points.map(CodableVector3.init), termination: termination, kind: .supplyDischarge, driftStartIndex: nil)
        }
        while travelled < length - AirflowConstants.degenerateLength {
            guard points.count < maximumPointCount else { return finish(.maximumLength) }
            if isIgnoringFurniture, !room.isInside(current, anyOf: ignored) {
                space = room
                isIgnoringFurniture = false
            }
            if let bend { direction = bend.direction(afterMeters: travelled) }
            let step = min(AirflowConstants.streamlineStepMeters, length - travelled)
            let next = current + direction * step
            switch space.trace(from: current, to: next) {
            case .clear:
                points.append(next)
                current = next
                travelled += step
            case .blocked(let stop, let normal):
                let moved = simd_distance(current, stop)
                guard !makesNoProgress(moved: moved, direction: direction) else { return finish(.hitWall) }
                travelled += moved
                appendIfDistinct(stop, to: &points)
                current = stop
                // The ceiling (the top of the room model) is followed to the wall; anything else ends the line.
                let atCeiling = normal.y < -AirflowConstants.ceilingFacingMinimum
                    && stop.y >= space.bounds.maximum.y - AirflowConstants.ceilingToleranceMeters
                guard atCeiling, let level = AirflowVents.unit(SIMD3(direction.x, 0, direction.z)), abs(direction.y) < 1 - AirflowConstants.degenerateLength
                else { return finish(.hitWall) }
                direction = level
                bend = nil
            case .leftRoom(let exit):
                travelled += simd_distance(current, exit)
                appendIfDistinct(exit, to: &points)
                return finish(.leftRoom)
            }
        }
        return finish(.throwSpent)
    }

    /// Task 55 (review B, minor 2): a blocked step that moved nothing while the line already runs
    /// level would come back to the same spot forever, so it ends the line.
    static func makesNoProgress(moved: Float, direction: SIMD3<Float>) -> Bool {
        moved <= AirflowConstants.degenerateLength && abs(direction.y) <= AirflowConstants.degenerateLength
    }

    static func appendIfDistinct(_ point: SIMD3<Float>, to points: inout [SIMD3<Float>]) {
        guard let last = points.last, simd_distance(last, point) > AirflowConstants.degenerateLength else { return }
        points.append(point)
    }
}
