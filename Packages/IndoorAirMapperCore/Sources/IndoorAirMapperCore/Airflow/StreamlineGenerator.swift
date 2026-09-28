import Foundation
import simd

/// Readable estimated pathways (spec §66): one per supply throw at the Less detail level, a bundle per supply
/// at Normal and More.
///
/// Each streamline follows the unit field direction in fixed steps, so point spacing says nothing about how fast
/// air moves. It is a path, never a speed.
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
        let room = Room(field: field, space: space)
        let outlets = AirflowOutletShare.outlets(of: input.hvac)
        // One grid for every route of this estimate; a route to any point is then only a quick search over it.
        let grid = outlets.isEmpty ? nil : AirflowDriftGrid(space: space)
        let lengths = grid.map(AirflowDriftLengths.init)
        var routes: [UUID: AirflowDriftRoute] = [:]
        if let grid {
            for outlet in outlets { routes[outlet.id] = AirflowDriftRoute(to: outlet.position, on: grid) }
        }
        var result = Pathways()
        var perVent: [[Traced]] = []
        for vent in input.hvac {
            let around = room.around(vent)
            let seeds = AirflowPathwaySeeds.supplySeeds(for: vent)
            let targets = AirflowOutletShare.targets(count: seeds.count, outlets: outlets, detail: input.settings.detail)
            let traced = seeds.indices.compactMap { index -> Traced? in
                trace(from: seeds[index], of: vent, choice: index, legs: targets[index].flatMap { routes[$0.id] }.map { [$0] } ?? [], room: around)
                    .map { Traced(vent: vent, seed: seeds[index], choice: index, line: $0) }
            }
            result.traced += traced.map(\.line)
            perVent.append(traced)
        }
        if input.settings.detail != .less {
            giveEveryOutletAPathway(&perVent, outlets: outlets, routes: routes, room: room, traced: &result.traced)
        }
        var groups: [[AirflowStreamline]] = []
        for traced in perVent where !traced.isEmpty {
            let kept: [AirflowStreamline]
            switch input.settings.detail {
            case .less:
                // One pathway per throw, as ever, but the most telling of the bundle traced for it.
                let throwIndices = Set(traced.map(\.seed.throwIndex)).sorted()
                kept = throwIndices.compactMap { index in
                    AirflowPathwaySelection.ranked(traced.filter { $0.seed.throwIndex == index }.map(\.line)).first
                }
            case .normal, .more:
                kept = traced.map(\.line)
            }
            // Best first, so dropping copies and thinning keep the most telling pathway of the vent.
            var lines = AirflowPathwaySpread.spread(AirflowPathwaySelection.ranked(kept))
            if let grid, let lengths, let vent = traced.first?.vent {
                let fan = Fan(vent: vent, detail: input.settings.detail, outlets: outlets, routes: routes, grid: grid, lengths: lengths, room: room.around(vent))
                lines = fannedOut(lines, fan, traced: &result.traced)
            }
            groups.append(lines)
        }
        // Only what is drawn is rounded; the choice of lines above is made on the traced ways.
        result.drawn = AirflowPathwaySelection.thinned(groups, toAtMost: AirflowConstants.maximumPathwaysPerRoom)
            .map { AirflowDriftRounding.rounded($0, in: space) }
        return result
    }

    private struct Traced {
        let vent: HVACAnnotation
        let seed: AirflowPathwaySeed
        let choice: Int
        var line: AirflowStreamline
    }

    /// An outlet the shared targets did not reach (walls or furniture in the way) gets one more try: the first seed,
    /// vent by vent, whose pathway gets there when it heads for that outlet. It takes the place of a pathway whose
    /// outlet has others, or of one that reached none, so no outlet loses its only pathway; otherwise it is added.
    private static func giveEveryOutletAPathway(
        _ perVent: inout [[Traced]],
        outlets: [AirflowOutlet],
        routes: [UUID: AirflowDriftRoute],
        room: Room,
        traced: inout [AirflowStreamline]
    ) {
        guard outlets.count > 1 else { return }
        for outlet in outlets {
            let reached = perVent.flatMap { $0 }.compactMap { AirflowOutletShare.outlet(reachedBy: $0.line, among: outlets) }
            guard !reached.contains(outlet.id) else { continue }
            search: for ventIndex in perVent.indices {
                for entryIndex in perVent[ventIndex].indices {
                    let entry = perVent[ventIndex][entryIndex]
                    guard let line = trace(from: entry.seed, of: entry.vent, choice: entry.choice, legs: routes[outlet.id].map { [$0] } ?? [], room: room.around(entry.vent)) else { continue }
                    traced.append(line)
                    guard AirflowOutletShare.outlet(reachedBy: line, among: outlets) == outlet.id else { continue }
                    let own = AirflowOutletShare.outlet(reachedBy: entry.line, among: outlets)
                    var replacement = entry
                    replacement.line = line
                    if own == nil || reached.filter({ $0 == own }).count > 1 {
                        perVent[ventIndex][entryIndex] = replacement
                    } else {
                        perVent[ventIndex].append(replacement)
                    }
                    break search
                }
            }
        }
    }

    /// The field and room a pathway is traced through. A vent inside a piece of furniture's box (a floor register
    /// under a sofa) sees that furniture removed until its air has left the box, because RoomPlan's one box per
    /// object is not proof of a solid there. For every other vent the furniture stays an obstacle.
    struct Room {
        let field: AirflowField
        let space: AirflowSpace
        var ignored: Set<Int> = []

        /// Same test as the estimate's "inside furniture" note, so the note and the drawing always agree.
        func around(_ vent: HVACAnnotation) -> Room {
            var copy = self
            copy.ignored = space.obstacles(containingAnyOf: [vent.transform.position], tolerance: AirflowConstants.ventInsideObjectToleranceMeters)
            return copy
        }

        /// The room as seen while the air is still inside the ignored boxes.
        var start: (field: AirflowField, space: AirflowSpace) {
            guard !ignored.isEmpty else { return (field, space) }
            let open = space.ignoring(ignored)
            return (field.replacingSpace(open), open)
        }
    }

    /// The seed point counts toward the limit, so 15 m in 0.10 m steps gives at most 151 points.
    static let maximumPointCount = Int((AirflowConstants.streamlineMaximumLengthMeters / AirflowConstants.streamlineStepMeters).rounded()) + 1

    /// The pathway starts along its own seed direction and hands over to the field over `throwBlendLengthMeters`,
    /// so the pathways of one bundle open as a fan instead of lying on top of each other.
    private static func trace(from seedValue: AirflowPathwaySeed, of vent: HVACAnnotation, choice: Int, legs: [AirflowDriftRoute], room: Room) -> AirflowStreamline? {
        let seed = seedValue.facePoint + seedValue.direction * AirflowConstants.streamlineSeedOffsetMeters
        let space = room.start.space
        // A supply aimed into its own wall, or placed outside the scanned room, has no pathway to show. The way out
        // is checked from the vent's center: a detected face is often tilted a few degrees against the simplified
        // room model, so the edge of a floor register can dip below the model's floor while its air still rises.
        guard space.isUsable(seed),
              space.trace(from: vent.transform.position, to: seed, ignoringFirstMeters: AirflowConstants.mountingSurfaceToleranceMeters) == .clear
        else {
            AppLog.airflow.debug("Skipped a streamline whose seed is not in usable room space")
            return nil
        }
        return follow(from: seed, hvacID: seedValue.hvacID, throwDirection: seedValue.direction, choice: choice, legs: legs, room: room)
    }

    /// `legs` are the drift's way: through a way point first when there are two, then to the outlet. A line that
    /// starts as drift (`throwDirection` nil) branches off where another line's air stream ended.
    static func follow(from seed: SIMD3<Float>, hvacID: UUID, throwDirection: SIMD3<Float>?, choice: Int, legs: [AirflowDriftRoute], room: Room) -> AirflowStreamline {
        var (field, space) = room.start
        var isIgnoringFurniture = !room.ignored.isEmpty
        var points = [seed]
        var current = seed
        var travelled: Float = 0
        var driftStartIndex: Int? = throwDirection == nil ? 0 : nil
        var hasLeftCover = throwDirection == nil
        var leg = 0
        var route: AirflowDriftRoute? { legs.indices.contains(leg) ? legs[leg] : nil }
        // Once the way to the leg's target is clear it stays clear while the line heads straight for it; a wall that
        // turns up is met by the step itself, and then the way is looked at again.
        var legIsStraight = false
        func finish(_ termination: StreamlineTermination) -> AirflowStreamline {
            AirflowStreamline(sourceHVACID: hvacID, points: points.map(CodableVector3.init), termination: termination, kind: .supplyDischarge, driftStartIndex: driftStartIndex)
        }

        /// Where the air stream is stopped for good (in a corner, or where its influences cancel) while the room
        /// has a return or exhaust, the throw is spent there and general drift carries the air on. Without one
        /// nothing says where the air goes next, and the pathway ends.
        func carriesOnAsDrift() -> Bool {
            guard driftStartIndex == nil, !field.sinks.isEmpty else { return false }
            driftStartIndex = points.count - 1
            return true
        }

        while true {
            // Once out of the furniture box it started in, the pathway meets that furniture like any other.
            if isIgnoringFurniture, !room.space.isInside(current, anyOf: room.ignored) {
                (field, space) = (room.field, room.space)
                isIgnoringFurniture = false
            }
            if field.isNearSink(current) { return finish(.reachedSink) }
            if points.count >= maximumPointCount { return finish(.maximumLength) }
            // Through the way point, on to the outlet.
            if leg + 1 < legs.count, simd_distance(SIMD2(current.x, current.z), SIMD2(legs[leg].target.x, legs[leg].target.z)) <= AirflowConstants.driftWayPointReachMeters {
                leg += 1
                legIsStraight = false
            }
            // Once past the supply's throw the pathway stays general drift, even if it passes another supply's throw.
            if driftStartIndex == nil, field.throwShare(at: current) < AirflowConstants.airStreamEndShare {
                driftStartIndex = points.count - 1
            }
            if driftStartIndex != nil, !legIsStraight, let route { legIsStraight = route.isStraight(from: current) }
            let fieldDirection = driftStartIndex == nil ? field.direction(at: current) : field.driftDirection(at: current, along: route, straight: legIsStraight)
            guard var direction = fieldDirection else {
                if carriesOnAsDrift() { continue }
                return finish(.stagnated)
            }
            if driftStartIndex == nil, let throwDirection, travelled < AirflowConstants.throwBlendLengthMeters {
                let own = 1 - travelled / AirflowConstants.throwBlendLengthMeters
                direction = AirflowVents.unit(own * throwDirection + (1 - own) * direction) ?? direction
            }
            travelled += AirflowConstants.streamlineStepMeters
            let next = current + direction * AirflowConstants.streamlineStepMeters
            switch space.trace(from: current, to: next) {
            case .clear:
                points.append(next)
                current = next
            case .blocked(let stop, let normal):
                appendIfDistinct(stop, to: &points)
                legIsStraight = false
                // Air stopped by the underside of furniture spreads under it and leaves through an open side, once.
                if !hasLeftCover, normal.y < -AirflowConstants.undersideNormalMinimum,
                   let cover = room.space.obstacles(covering: stop).subtracting(room.ignored).sorted().lazy
                       .compactMap({ room.space.underside(ofObstacle: $0, over: stop) }).first {
                    hasLeftCover = true
                    switch AirflowCoverEscape.outcome(from: stop, under: cover, in: room.space, choice: choice) {
                    case .closed:
                        return finish(.hitWall)
                    case .way(let way):
                        switch leave(from: stop, by: way, space: space, points: &points) {
                        case .moved(let end):
                            current = end
                            // Out from under the cover the throw is spent: general drift carries the air on.
                            if driftStartIndex == nil { driftStartIndex = points.count - 1 }
                            continue
                        case .ended(let termination):
                            return finish(termination)
                        }
                    }
                }
                switch redirect(from: stop, direction: direction, turningHeadOnToward: field.driftDirection(at: stop, along: route), along: normal, space: space, points: &points) {
                case .moved(let end):
                    current = end
                case .ended(let termination):
                    if termination == .hitWall, carriesOnAsDrift() {
                        current = points[points.count - 1]
                        continue
                    }
                    return finish(termination)
                }
            case .leftRoom(let exit):
                appendIfDistinct(exit, to: &points)
                return finish(.leftRoom)
            }
        }
    }
}
