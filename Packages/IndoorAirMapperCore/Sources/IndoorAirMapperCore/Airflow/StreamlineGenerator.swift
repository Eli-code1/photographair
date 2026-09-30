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
        var result = Pathways()
        var groups: [[AirflowStreamline]] = []
        for vent in input.hvac {
            let around = room.around(vent)
            let seeds = AirflowPathwaySeeds.supplySeeds(for: vent)
            let traced = seeds.indices.compactMap { index -> Traced? in
                trace(from: seeds[index], of: vent, choice: index, room: around).map { Traced(seed: seeds[index], line: $0) }
            }
            result.traced += traced.map(\.line)
            guard !traced.isEmpty else { continue }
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
            groups.append(AirflowPathwaySpread.spread(AirflowPathwaySelection.ranked(kept)))
        }
        result.drawn = AirflowPathwaySelection.thinned(groups, toAtMost: AirflowConstants.maximumPathwaysPerRoom)
        return result
    }

    private struct Traced {
        let seed: AirflowPathwaySeed
        let line: AirflowStreamline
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
    private static func trace(from seedValue: AirflowPathwaySeed, of vent: HVACAnnotation, choice: Int, room: Room) -> AirflowStreamline? {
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
        return follow(from: seed, hvacID: seedValue.hvacID, throwDirection: seedValue.direction, choice: choice, room: room)
    }

    /// Task 50: a pathway is the supply's own air stream and nothing more. It ends where the throw is spent, and it
    /// is never led on to a return or exhaust: a return draws air only from about one grille width, so a line from
    /// the supply into it would claim a path nobody knows.
    static func follow(from seed: SIMD3<Float>, hvacID: UUID, throwDirection: SIMD3<Float>, choice: Int, room: Room) -> AirflowStreamline {
        var (field, space) = room.start
        var isIgnoringFurniture = !room.ignored.isEmpty
        var points = [seed]
        var current = seed
        var travelled: Float = 0
        var hasLeftCover = false
        func finish(_ termination: StreamlineTermination) -> AirflowStreamline {
            AirflowStreamline(sourceHVACID: hvacID, points: points.map(CodableVector3.init), termination: termination, kind: .supplyDischarge, driftStartIndex: nil)
        }

        while true {
            // Once out of the furniture box it started in, the pathway meets that furniture like any other.
            if isIgnoringFurniture, !room.space.isInside(current, anyOf: room.ignored) {
                (field, space) = (room.field, room.space)
                isIgnoringFurniture = false
            }
            if points.count >= maximumPointCount { return finish(.maximumLength) }
            if field.throwShare(at: current) < AirflowConstants.airStreamEndShare { return finish(.throwSpent) }
            guard var direction = field.supplyDirection(at: current) else { return finish(.stagnated) }
            if travelled < AirflowConstants.throwBlendLengthMeters {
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
                        case .moved:
                            // Out from under the cover the throw is spent.
                            return finish(.throwSpent)
                        case .ended(let termination):
                            return finish(termination)
                        }
                    }
                }
                switch redirect(from: stop, direction: direction, along: normal, space: space, points: &points) {
                case .moved(let end):
                    current = end
                case .ended(let termination):
                    return finish(termination)
                }
            case .leftRoom(let exit):
                appendIfDistinct(exit, to: &points)
                return finish(.leftRoom)
            }
        }
    }
}
