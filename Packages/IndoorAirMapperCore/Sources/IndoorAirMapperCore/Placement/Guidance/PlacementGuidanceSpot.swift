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
        } else {
            // Unknown device: the proposed height is where its intake should be, with the base taken at the intake.
            intakeAbove = sampler?.intakeHeightAboveBaseMeters ?? 0
            let deviceHeight = sampler?.heightMeters ?? intakeAbove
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
            onStand: candidate.supportingObject == nil,
            basePosition: SIMD3(point.x, Float(floorY + base), point.z),
            intakePosition: SIMD3(point.x, Float(floorY + intake), point.z)
        )
    }

    /// All ten principles for one spot, in principle order.
    static func checks(
        for spot: PlacementGuidanceSpot,
        in room: PlacementGeometry,
        sampler: SamplerDimensions.Entry?,
        guidance g: PlacementGuidance,
        text: Bool = true
    ) -> [PlacementPrincipleCheck] {
        let intake = spot.intakePosition
        let supportID = spot.candidate.supportingObject?.object.id
        let supplies = room.vents.compactMap { vent -> PlacementSupplyMeasurement? in
            guard vent.type == .supply else { return nil }
            let offset = intake - vent.position
            let distance = simd_length(offset)
            var angle: Double?
            if distance > 0, !vent.knownDischargeDirections.isEmpty {
                angle = vent.knownDischargeDirections.map { direction in
                    Double(acos(min(max(simd_dot(offset / distance, direction), -1), 1))) * 180 / .pi
                }.min()
            }
            let clear: Bool? = angle == nil ? nil : (room.lineFromSupply(vent.position, to: intake, supportingObjectID: supportID) == .clear)
            return PlacementSupplyMeasurement(label: vent.label, meters: Double(distance), angleDegrees: angle, lineClear: clear)
        }
        let sinks = room.vents.filter { $0.type == .returnAir || $0.type == .exhaust }
        let nearestSink = sinks.map { Double(simd_distance(intake, $0.position)) }.min()
        let nearestSupply = supplies.map(\.meters).min()
        let seatDistance = room.seats.compactMap { horizontalDistance(intake, to: $0, in: room) }.min()
        let doorDistance = room.openings.filter { $0.kind == .door || $0.kind == .opening }
            .compactMap { room.openingDistance(intake, $0).map(Double.init) }.min()
        let windowDistance = room.openings.filter { $0.kind == .window }
            .compactMap { room.openingDistance(intake, $0).map(Double.init) }.min()

        let flat = PlacementFootprint.flatten(intake)
        let edges = room.footprint?.edgeDistances(flat) ?? []
        let wallRectangles = room.wallCorners.compactMap { DerivedMetrics.distanceToRectangle(point: intake, corners: $0) }
        let wallCandidates = edges.map(Double.init) + wallRectangles
        let nearestWall = wallCandidates.min()
        // Corners: the floor outline's edges stand for the walls, scanned or not. Without an outline, the scanned walls.
        let cornerSource = edges.isEmpty ? wallRectangles : edges.map(Double.init)
        let wallsInCorner = cornerSource.filter { $0 <= g.cornerWithinMeters }.count

        let others = room.objects.filter { $0.object.id != supportID }
        let nearestObject = others.compactMap { room.distance(intake, to: $0).map(Double.init) }.min()
        let deviceTop = spot.basePosition.y + Float(sampler?.heightMeters ?? 0)
        let overheadGap = others.compactMap { labeled -> Double? in
            guard let local = labeled.local(spot.basePosition) else { return nil }
            let half = labeled.halfSize
            guard abs(local.x) <= half.x, abs(local.z) <= half.z else { return nil }
            let bottom = labeled.center.y - half.y
            guard bottom >= spot.basePosition.y else { return nil }
            return Double(bottom - deviceTop)
        }.min()

        let sourceCategories = Set(g.sourceCategories.map { $0.lowercased() })
        let nearestSource = room.objects
            .filter { sourceCategories.contains($0.object.category.lowercased()) }
            .compactMap { labeled in room.distance(intake, to: labeled).map { (labeled: labeled, meters: Double($0)) } }
            .min { $0.meters < $1.meters }
            .map { (label: "\($0.labeled.label) \($0.labeled.object.category.lowercased())", meters: $0.meters) }
        let nearestSampler = room.samplers.map { Double(simd_distance(intake, $0)) }.min()

        let center = room.outlineCenter.map { Double(simd_distance(flat, $0)) }
        let radius = room.outlineRadius.map(Double.init)

        return [
            PlacementPrinciples.breathingHeight(intakeMeters: spot.intakeHeightAboveFloorMeters, g, text: text),
            PlacementPrinciples.supplyStream(supplies: supplies, g, text: text),
            PlacementPrinciples.towardReturn(nearestSinkMeters: nearestSink, nearestSupplyMeters: nearestSupply, g, text: text),
            PlacementPrinciples.nearPeople(nearestSeatMeters: seatDistance, g, text: text),
            PlacementPrinciples.doorsAndWindows(nearestDoorMeters: doorDistance, nearestWindowMeters: windowDistance, g, text: text),
            PlacementPrinciples.wallsAndCorners(nearestWallMeters: nearestWall, wallsWithinCornerDistance: wallsInCorner, g, text: text),
            PlacementPrinciples.freeAir(nearestObjectMeters: nearestObject, overheadGapMeters: overheadGap, g, text: text),
            PlacementPrinciples.otherSources(nearestSource: nearestSource, nearestSamplerMeters: nearestSampler, g, text: text),
            PlacementPrinciples.stableAndReachable(intakeMeters: spot.intakeHeightAboveFloorMeters, onFurniture: !spot.onStand, g, text: text),
            PlacementPrinciples.central(distanceFromMiddleMeters: center, roomRadiusMeters: radius, text: text),
        ]
    }

    /// Distance seen from above to the object's footprint, where a person on a seat would be.
    private static func horizontalDistance(_ point: SIMD3<Float>, to object: PlacementLabeledObject, in room: PlacementGeometry) -> Double? {
        let level = SIMD3<Float>(point.x, object.center.y, point.z)
        return room.distance(level, to: object).map(Double.init)
    }
}
