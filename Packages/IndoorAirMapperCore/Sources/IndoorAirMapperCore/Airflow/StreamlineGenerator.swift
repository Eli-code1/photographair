import Foundation
import simd

/// Readable estimated pathways (spec §66), since task 74 a bundle of long jets per supply: one line per throw at
/// the Less detail level, the whole fan at Normal and More.
///
/// A line leaves the vent's face along its seed direction in fixed steps and keeps the fan's shape: the spread of
/// a jet is physics, its length is not (the literature check). It runs along the room's surfaces it meets: a
/// ceiling jet is pressed to the ceiling until the wall and turns down the wall there; a jet that meets a wall or
/// the floor at an angle runs on along it; one that meets a wall head on ends, since nothing says which way along
/// the wall it spreads. Furniture larger than `obstacleMinimumSizeMeters` ends it (task 68), and so does the place
/// where another supply's jet is the stronger one. It ends at the plausible upper throw of its vent
/// (`throwLengthMeters`) and is drawn fading over that length. It is never led to a return or exhaust and never
/// bends toward one: a return draws air only from about one grille width. Point spacing says nothing about how
/// fast air moves. It is a path, never a speed.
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
        let field = estimator.field(for: input)
        guard let space = field.space else { return Pathways() }
        var result = Pathways()
        var groups: [[AirflowStreamline]] = []
        for vent in input.hvac {
            var seeds = AirflowPathwaySeeds.supplySeeds(for: vent, perThrow: input.settings.detail == .less ? 1 : nil)
            if let into = AirflowWallFootRegister.intoRoom(for: vent, space: space) {
                seeds = AirflowWallFootRegister.bent(seeds, into: into)
            }
            let ignored = space.obstacles(containingAnyOf: [vent.transform.position], tolerance: AirflowConstants.ventInsideObjectToleranceMeters)
            let length = throwLengthMeters(of: vent)
            let traced = seeds.compactMap { trace(from: $0, of: vent, length: length, field: field, space: space, ignoring: ignored) }
            result.traced += traced
            // Longest first, so dropping copies and thinning keep the most telling line of the vent.
            if !traced.isEmpty { groups.append(AirflowPathwaySpread.spread(AirflowPathwaySelection.ranked(traced))) }
        }
        result.drawn = AirflowPathwaySelection.thinned(groups, toAtMost: AirflowConstants.maximumPathwaysPerRoom)
        return result
    }

    /// The plausible upper throw of a supply, the length its lines are drawn and fade over:
    /// `throwLengthPerLongerSide` times the longer side of the vent, within `throwLengthRangeMeters`; the shortest
    /// when the size is not known. A choice for the picture, not a measured throw.
    static func throwLengthMeters(of vent: HVACAnnotation) -> Float {
        let range = AirflowConstants.throwLengthRangeMeters
        guard let longer = [vent.widthMeters, vent.heightMeters].compactMap(AirflowVentFace.length).max() else { return range.lowerBound }
        return min(max(longer * AirflowConstants.throwLengthPerLongerSide, range.lowerBound), range.upperBound)
    }

    /// The seed point counts toward the limit: 15 m in 0.10 m steps gives at most 151 points.
    static var maximumPointCount: Int {
        Int((AirflowConstants.streamlineMaximumLengthMeters / AirflowConstants.streamlineStepMeters).rounded()) + 1
    }

    /// The surface a line runs along, which decides which way it turns at a wall it meets head on.
    enum RiddenSurface: Equatable {
        case none, ceiling, floor
    }

    /// One jet line. A vent inside a piece of furniture's box (a floor register under a sofa) sees that furniture
    /// removed until its air has left the box, because RoomPlan's one box per object is not proof of a solid there.
    /// Nil when the line cannot start: a supply aimed into its own wall, or placed outside the scanned room.
    static func trace(from seed: AirflowPathwaySeed, of vent: HVACAnnotation, length: Float, field: AirflowField, space room: AirflowSpace, ignoring ignored: Set<Int>) -> AirflowStreamline? {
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
            AppLog.airflow.debug("Skipped a jet line whose start is not in usable room space")
            return nil
        }
        var points = [start]
        var current = start
        // Audit PLACE-8: a line that leaves the walls seen from above (through a gap of a partial scan, or a corner where
        // two walls don't quite meet) ends there, at its last point inside, as a line through an opening does. Only
        // for a line that starts inside, so an outline that can't tell (fewer than three walls) changes nothing, and
        // only once it is clearly out (`isClearlyOutsideWalls`): a full partition makes the count of crossings unsure.
        let startsInsideWalls = room.isInsideWalls(start)
        var lastInside = 0
        var direction = seed.direction
        var travelled: Float = 0
        // A line along a surface stops bending: it follows the surface from there.
        var bend = seed.bend
        var riding: RiddenSurface = seed.ridesCeiling ? .ceiling : .none
        func finish(_ termination: StreamlineTermination) -> AirflowStreamline? {
            // A line that is stopped at once (a supply aimed into its own wall) says nothing, and is not drawn.
            guard travelled >= AirflowConstants.fanMinimumLineMeters else { return nil }
            // A ceiling jet that ran on to the wall past its upper throw fades over the way it went.
            return AirflowStreamline(sourceHVACID: seed.hvacID, points: points.map(CodableVector3.init), termination: termination, kind: .supplyDischarge, driftStartIndex: nil, throwLengthMeters: max(length, travelled))
        }
        func endOutside() -> AirflowStreamline? {
            points.removeSubrange((lastInside + 1)...)
            return finish(.leftRoom)
        }
        func isSpent() -> Bool { travelled >= length - AirflowConstants.degenerateLength }
        // Along the ceiling the jet runs on to the wall whatever its length (the Coanda effect extends the throw).
        while !isSpent() || riding == .ceiling {
            guard points.count < maximumPointCount else { return finish(.maximumLength) }
            if isIgnoringFurniture, !room.isInside(current, anyOf: ignored) {
                space = room
                isIgnoringFurniture = false
            }
            if let bend { direction = bend.direction(afterMeters: travelled) }
            let step = isSpent() ? AirflowConstants.streamlineStepMeters : min(AirflowConstants.streamlineStepMeters, length - travelled)
            let next = current + direction * step
            switch space.trace(from: current, to: next) {
            case .clear:
                if startsInsideWalls, isClearlyOutsideWalls(next, room: room) { return endOutside() }
                guard !revisits(next, points) else { return finish(.stagnated) }
                points.append(next)
                if room.isInsideWalls(next) { lastInside = points.count - 1 }
                current = next
                travelled += step
                // Where another supply's jet is the stronger one, this line ends (task 74).
                if field.isAnotherJetStronger(than: vent.id, ownStrength: AirflowField.jetStrength(afterMeters: travelled), at: next) {
                    return finish(.metAnotherJet)
                }
            case .blocked(let stop, let normal):
                let moved = simd_distance(current, stop)
                // The side of the box around the room beyond a gap in the walls is no surface to follow.
                if startsInsideWalls, isClearlyOutsideWalls(stop, room: room) { return endOutside() }
                guard !makesNoProgress(moved: moved, direction: direction) else { return finish(.hitWall) }
                let isRoomSurface = isRoomSurface(stop, from: current, to: next, room: room)
                travelled += moved
                appendIfDistinct(stop, to: &points)
                if room.isInsideWalls(stop) { lastInside = points.count - 1 }
                current = stop
                if isSpent() { return finish(.throwSpent) }
                // A jet stopped at once while heading back into the surface its vent sits on is aimed into its own
                // wall, and its side lines do not graze along that wall. A jet that only brushes the surface it hangs
                // on (a slot blowing a little upward along its ceiling) turns along it like any other.
                if travelled < AirflowConstants.fanMinimumLineMeters, simd_dot(seed.direction, face.normal) < -AirflowConstants.ownSurfaceMinimumCosine {
                    return finish(.hitWall)
                }
                // Furniture ends the jet (task 68); the room's surfaces turn it.
                guard isRoomSurface, let turned = turned(direction, onSurfaceWith: normal, riding: riding) else { return finish(.hitWall) }
                direction = turned
                bend = nil
                riding = surface(at: stop, normal: normal, space: space)
            case .leftRoom(let exit):
                travelled += simd_distance(current, exit)
                appendIfDistinct(exit, to: &points)
                return finish(.leftRoom)
            }
        }
        return finish(.throwSpent)
    }

    /// Audit PLACE-8: outside the walls seen from above, with half the view open, and farther than
    /// `outsideWallsMarginMeters` from every wall.
    static func isClearlyOutsideWalls(_ point: SIMD3<Float>, room: AirflowSpace) -> Bool {
        guard room.isOpenlyOutsideWalls(point) else { return false }
        return (room.nearestWallFoot(from: point)?.distance ?? 0) > outsideWallsMarginMeters
    }

    /// Two steps of a line: near a wall, the outline's inside and outside are not trusted.
    static let outsideWallsMarginMeters: Float = 2 * AirflowConstants.streamlineStepMeters

    /// Task 55 (review B, minor 2): a blocked step that moved nothing while the line already runs
    /// level would come back to the same spot forever, so it ends the line.
    static func makesNoProgress(moved: Float, direction: SIMD3<Float>) -> Bool {
        moved <= AirflowConstants.degenerateLength && abs(direction.y) <= AirflowConstants.degenerateLength
    }

    /// Task 74: a line that comes back to a point it already passed is going round on a surface, and ends.
    static func revisits(_ point: SIMD3<Float>, _ points: [SIMD3<Float>]) -> Bool {
        points.dropLast(2).contains { simd_distance($0, point) < AirflowConstants.surfaceRevisitDistanceMeters }
    }

    /// True when the step was stopped by a wall, the floor, a closed door or window, or the top of the room, and
    /// not by furniture: the same step traced without furniture stops at the same place.
    static func isRoomSurface(_ stop: SIMD3<Float>, from current: SIMD3<Float>, to next: SIMD3<Float>, room: AirflowSpace) -> Bool {
        guard case .blocked(let wallStop, _) = room.withoutObstacles.trace(from: current, to: next) else { return false }
        return simd_distance(wallStop, stop) <= AirflowConstants.wallStandoffMeters * 5
    }

    /// Which surface a stopped line is on: the top of the room model, the floor, or a wall (`none`).
    static func surface(at stop: SIMD3<Float>, normal: SIMD3<Float>, space: AirflowSpace) -> RiddenSurface {
        if normal.y < -AirflowConstants.ceilingFacingMinimum, stop.y >= space.bounds.maximum.y - AirflowConstants.ceilingToleranceMeters { return .ceiling }
        if normal.y > AirflowConstants.ceilingFacingMinimum, stop.y <= space.bounds.minimum.y + AirflowConstants.ceilingToleranceMeters { return .floor }
        return .none
    }

    /// The way a jet goes on along the surface it met: along the surface where it arrived at an angle; down the wall
    /// from the ceiling it rode, or up the wall from the floor, where it arrived head on. Nil where nothing says
    /// which way: a free jet head on at a wall, or any jet head on at the floor or the ceiling.
    static func turned(_ direction: SIMD3<Float>, onSurfaceWith normal: SIMD3<Float>, riding: RiddenSurface) -> SIMD3<Float>? {
        let alongSurface = direction - simd_dot(direction, normal) * normal
        if simd_length(alongSurface) >= AirflowConstants.surfaceRedirectMinimumTangent, let along = AirflowVents.unit(alongSurface) {
            return along
        }
        guard abs(normal.y) < AirflowConstants.wallFacingMaximumRise else { return nil }
        switch riding {
        case .ceiling: return SIMD3(0, -1, 0)
        case .floor: return SIMD3(0, 1, 0)
        case .none: return nil
        }
    }

    static func appendIfDistinct(_ point: SIMD3<Float>, to points: inout [SIMD3<Float>]) {
        guard let last = points.last, simd_distance(last, point) > AirflowConstants.degenerateLength else { return }
        points.append(point)
    }
}
