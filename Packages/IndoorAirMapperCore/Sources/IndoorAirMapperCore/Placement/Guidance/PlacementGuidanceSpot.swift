import Foundation
import simd

/// The lowest and highest height of the sampler's base above the surface a stand stands on. A setting of the
/// owner's equipment. Nil means no limit (the owner's tripod "can be as low or high as we want").
public struct PlacementHeightRange: Codable, Equatable, Sendable {
    public var lowestMeters: Double
    public var highestMeters: Double

    public init(lowestMeters: Double, highestMeters: Double) {
        self.lowestMeters = lowestMeters
        self.highestMeters = highestMeters
    }
}

/// A candidate spot with the sampler's heights chosen: where its base and its intake would be.
struct PlacementGuidanceSpot: Sendable {
    let candidate: PlacementCandidate
    let baseHeightAboveFloorMeters: Double
    let intakeHeightAboveFloorMeters: Double
    /// True for a floor spot: a stand holds the sampler at this height.
    let onStand: Bool
    let basePosition: SIMD3<Float>
    let intakePosition: SIMD3<Float>
}

/// Chooses heights (step 2 of "How a suggestion is made") and measures what the principles need.
enum PlacementGuidanceMeasure {
    /// The spot with its heights, or nil when the sampler cannot be placed there (an unknown sampler type on a
    /// furniture top, or a stand that cannot fit under the ceiling).
    static func spot(
        for candidate: PlacementCandidate,
        in room: PlacementGeometry,
        sampler: SamplerDimensions.Entry?,
        standHeightRange: PlacementHeightRange?,
        standAvailable: Bool = true,
        guidance g: PlacementGuidance
    ) -> PlacementGuidanceSpot? {
        let surface = candidate.surfaceHeightAboveFloorMeters
        let base: Double
        let intakeAbove: Double
        if candidate.supportingObject != nil {
            // On a top the height is the top plus the device's own intake height. Unknown device: no height.
            guard let known = sampler?.intakeHeightAboveBaseMeters else { return nil }
            intakeAbove = known
            base = surface
        } else if !standAvailable {
            // Without a tripod the device stands on the floor, and its intake is where the device puts it.
            intakeAbove = sampler?.intakeHeightAboveBaseMeters ?? 0
            base = 0
        } else {
            // On a stand the device sits on its tripod mount, when it has one. Unknown device: the proposed
            // height is where its intake should be, with the base taken at the intake.
            intakeAbove = sampler?.onTripod?.intakeHeightAboveBaseMeters ?? sampler?.intakeHeightAboveBaseMeters ?? 0
            let deviceHeight = sampler?.onTripod?.heightMeters ?? sampler?.heightMeters ?? intakeAbove
            var lowest = standHeightRange?.lowestMeters ?? 0
            var highest = standHeightRange?.highestMeters ?? .greatestFiniteMagnitude
            if let ceiling = room.ceilingY.map({ Double($0 - room.floorY) }) {
                highest = min(highest, ceiling - deviceHeight)
            }
            lowest = max(lowest, 0)
            guard highest >= lowest else { return nil }
            base = min(max(g.bestIntakeHeightMeters - intakeAbove, lowest), highest)
        }
        let intake = base + intakeAbove
        let point = candidate.position
        let floorY = Double(room.floorY)
        return PlacementGuidanceSpot(
            candidate: candidate,
            baseHeightAboveFloorMeters: base,
            intakeHeightAboveFloorMeters: intake,
            onStand: candidate.supportingObject == nil && standAvailable,
            basePosition: SIMD3(point.x, Float(floorY + base), point.z),
            intakePosition: SIMD3(point.x, Float(floorY + intake), point.z)
        )
    }

    /// Per-room values the principles need, computed once instead of once per spot.
    struct Context: Sendable {
        let room: PlacementGeometry
        let supplies: [PlacementLabeledVent]
        let sinks: [PlacementLabeledVent]
        let doors: [PlacementLabeledOpening]
        let openWindows: [PlacementLabeledOpening]
        let closedWindows: [PlacementLabeledOpening]
        let sources: [(object: PlacementLabeledObject, label: String)]
        /// Task 143: the way air goes from each supply and each return or exhaust, in the same order.
        let supplyWays: [PlacementAirWay]
        let sinkWays: [PlacementAirWay]
        /// The wall crossings the searches tried, once per room.
        var airWaySearchTests: Int { (supplyWays + sinkWays).map(\.searchTests).reduce(0, +) }

        init(room: PlacementGeometry, guidance g: PlacementGuidance) {
            self.room = room
            // Audit H14: a vent of unknown type may be a supply, so the supply rule judges a spot near it too.
            supplies = room.vents.filter { $0.type == .supply || $0.type == .unknown }
            sinks = room.vents.filter { g.ventTypesWhereAirLeaves.contains($0.type) }
            supplyWays = supplies.map { PlacementAirWay(vent: $0.position, room: room) }
            sinkWays = sinks.map { PlacementAirWay(vent: $0.position, room: room) }
            doors = room.openings.filter { $0.kind == .door || $0.kind == .opening }
            // Version 3: an open (or partly open) window counts like a door; closed or not known ones only weaken.
            openWindows = room.openings.filter { $0.kind == .window && $0.isOpen == true }
            closedWindows = room.openings.filter { $0.kind == .window && $0.isOpen != true }
            let categories = Set(g.sourceCategories.map { $0.lowercased() })
            sources = room.objects
                .filter { categories.contains($0.object.category.lowercased()) }
                .map { ($0, PlacementGuidanceText.objectName($0.object.category)) }
        }
    }

    /// How much costly work an evaluation did, so tests can bound the work instead of the wall clock.
    struct Work: Equatable, Sendable {
        var spots = 0
        var lineOfSightTests = 0
        var objectDistanceTests = 0
        /// Task 143: wall crossings tried for the way between a vent and a spot.
        var airWayTests = 0
    }

    /// All ten principles for one spot, in principle order.
    static func checks(
        for spot: PlacementGuidanceSpot,
        in room: PlacementGeometry,
        sampler: SamplerDimensions.Entry?,
        guidance g: PlacementGuidance,
        text: Bool = true
    ) -> [PlacementPrincipleCheck] {
        var work = Work()
        return checks(for: spot, context: Context(room: room, guidance: g), sampler: sampler, guidance: g, text: text, work: &work)
    }

    static func checks(
        for spot: PlacementGuidanceSpot,
        context: Context,
        sampler: SamplerDimensions.Entry?,
        guidance g: PlacementGuidance,
        text: Bool,
        work: inout Work
    ) -> [PlacementPrincipleCheck] {
        let room = context.room
        work.spots += 1
        let intake = spot.intakePosition
        let supportID = spot.candidate.supportingObject?.object.id
        let reach = Float(g.supplyStreamReachMeters)
        var supplies: [PlacementSupplyMeasurement] = []
        for (vent, airWay) in zip(context.supplies, context.supplyWays) {
            let offset = intake - vent.position
            let distance = simd_length(offset)
            // Task 143: how far its air goes to the spot, round any wall between.
            let way = airWay.way(to: intake, tests: &work.airWayTests)
            var angle: Double?
            if distance > 0, !vent.knownDischargeDirections.isEmpty {
                angle = vent.knownDischargeDirections.map { direction in
                    Double(acos(min(max(simd_dot(offset / distance, direction), -1), 1))) * 180 / .pi
                }.min()
            }
            // The straight line only matters inside the stream's cone and reach, so it is tested only there.
            var clear: Bool?
            if let angle, angle <= g.supplyStreamHalfAngleDegrees, distance <= reach {
                work.lineOfSightTests += 1
                clear = room.lineFromSupply(vent.position, to: intake, supportingObjectID: supportID) == .clear
            }
            supplies.append(PlacementSupplyMeasurement(label: vent.name, meters: Double(way.meters ?? distance), angleDegrees: angle, lineClear: clear,
                                                       aroundAWall: way.isAroundAWall, closedOff: way == .closedOff))
        }
        // Task 143: a return or exhaust behind a wall counts by the way round it, and one the walls close off doesn't.
        let sinkWays = zip(context.sinks, context.sinkWays).map { vent, airWay in (vent: vent, way: airWay.way(to: intake, tests: &work.airWayTests)) }
        let nearestSink = sinkWays
            .compactMap { entry in entry.way.meters.map { (vent: entry.vent, meters: Double($0), around: entry.way.isAroundAWall) } }
            .min { $0.meters < $1.meters }
        let closedOffSink = nearestSink == nil ? sinkWays.first?.vent : nil
        let nearestSupply = supplies.filter { !$0.closedOff }.map(\.meters).min()
        let seatDistance = room.seats.compactMap { horizontalDistance(intake, to: $0, in: room) }.min()
        func nearest(_ openings: [PlacementLabeledOpening]) -> PlacementOpeningDistance? {
            openings.compactMap { opening in
                room.openingDistance(intake, opening).map { PlacementOpeningDistance(name: opening.name, meters: Double($0), isOpen: opening.isOpen) }
            }.min { $0.meters < $1.meters }
        }
        let nearestDoor = nearest(context.doors)
        let nearestOpenWindow = nearest(context.openWindows)
        let nearestClosedWindow = nearest(context.closedWindows)

        let flat = PlacementFootprint.flatten(intake)
        let edges = room.footprint?.edgeDistances(flat) ?? []
        let wallRectangles = room.wallCorners.compactMap { DerivedMetrics.distanceToRectangle(point: intake, corners: $0) }
        let nearestWall = (edges.map(Double.init) + wallRectangles).min()
        // Corners: the floor outline's edges stand for the walls, scanned or not, and the scanned walls add the inner
        // corners an outline of one rectangle misses. Audit PLACE-10: two of them near the spot make a corner only when
        // they meet at an angle, so two walls facing each other across a narrow room are no corner.
        let within = Float(g.cornerWithinMeters)
        let nearEdges = room.footprint?.edgeDirections(flat, within: within) ?? []
        let nearWalls = room.wallCorners.compactMap { corners -> SIMD2<Float>? in
            guard let d = DerivedMetrics.distanceToRectangle(point: intake, corners: corners), d <= g.cornerWithinMeters else { return nil }
            return PlacementCorner.footDirection(of: corners)
        }
        let nearCount = edges.isEmpty ? wallRectangles.filter { $0 <= g.cornerWithinMeters }.count : edges.filter { Double($0) <= g.cornerWithinMeters }.count
        let wallsInCorner = PlacementCorner.isCorner(nearEdges + nearWalls) ? 2 : min(nearCount, 1)

        // Free air: only objects whose bounding sphere reaches the clearance are measured.
        let clearance = Float(g.intakeClearanceMeters)
        var nearestObject: Double?
        var overheadGap: Double?
        let deviceTop = spot.basePosition.y + Float(sampler?.heightMeters ?? 0)
        for labeled in room.objects where labeled.object.id != supportID {
            let centerOffset = labeled.center - intake
            if simd_length(centerOffset) - labeled.boundingRadius < clearance {
                work.objectDistanceTests += 1
                if let d = room.distance(intake, to: labeled).map(Double.init), d < (nearestObject ?? .greatestFiniteMagnitude) {
                    nearestObject = d
                }
            }
            let horizontal = simd_length(SIMD2(centerOffset.x, centerOffset.z))
            if horizontal <= labeled.footprintRadius, let local = labeled.local(spot.basePosition),
               abs(local.x) <= labeled.halfSize.x, abs(local.z) <= labeled.halfSize.z {
                let bottom = labeled.center.y - labeled.halfSize.y
                if bottom >= spot.basePosition.y {
                    overheadGap = min(overheadGap ?? .greatestFiniteMagnitude, Double(bottom - deviceTop))
                }
            }
        }

        let nearestSource = context.sources
            .compactMap { source in room.distance(intake, to: source.object).map { (label: source.label, meters: Double($0)) } }
            .min { $0.meters < $1.meters }
        let nearestSampler = room.samplers.map { Double(simd_distance(intake, $0)) }.min()
        let center = room.outlineCenter.map { Double(simd_distance(flat, $0)) }
        let radius = room.outlineRadius.map(Double.init)

        return [
            PlacementPrinciples.breathingHeight(intakeMeters: spot.intakeHeightAboveFloorMeters, g, text: text),
            PlacementPrinciples.supplyStream(supplies: supplies, g, text: text),
            PlacementPrinciples.towardReturn(
                nearestSinkMeters: nearestSink?.meters, sinkName: nearestSink?.vent.name ?? closedOffSink?.name,
                sinkIsExhaust: (nearestSink?.vent ?? closedOffSink)?.type == .exhaust,
                nearestSupplyMeters: nearestSupply, sinkAroundAWall: nearestSink?.around ?? false, sinkClosedOff: closedOffSink != nil, g, text: text
            ),
            PlacementPrinciples.nearPeople(nearestSeatMeters: seatDistance, g, text: text),
            PlacementPrinciples.doorsAndWindows(nearestDoor: nearestDoor, nearestOpenWindow: nearestOpenWindow, nearestClosedWindow: nearestClosedWindow, g, text: text),
            PlacementPrinciples.wallsAndCorners(nearestWallMeters: nearestWall, wallsWithinCornerDistance: wallsInCorner, g, text: text),
            PlacementPrinciples.freeAir(nearestObjectMeters: nearestObject, overheadGapMeters: overheadGap, g, text: text),
            PlacementPrinciples.otherSources(nearestSource: nearestSource, nearestSamplerMeters: nearestSampler, g, text: text),
            PlacementPrinciples.stableAndReachable(intakeMeters: spot.intakeHeightAboveFloorMeters, onFurniture: spot.candidate.supportingObject != nil, onStand: spot.onStand, g, text: text),
            PlacementPrinciples.central(distanceFromMiddleMeters: center, roomRadiusMeters: radius, text: text),
        ]
    }

    /// Distance seen from above to the object's footprint, where a person on a seat would be.
    private static func horizontalDistance(_ point: SIMD3<Float>, to object: PlacementLabeledObject, in room: PlacementGeometry) -> Double? {
        let level = SIMD3<Float>(point.x, object.center.y, point.z)
        return room.distance(level, to: object).map(Double.init)
    }
}

extension PlacementAirWay.Result {
    /// The length of the way; nil when the walls close it off.
    var meters: Float? {
        switch self {
        case .straight(let meters), .aroundAWall(let meters): return meters
        case .closedOff: return nil
        }
    }

    var isAroundAWall: Bool {
        if case .aroundAWall = self { return true }
        return false
    }
}
