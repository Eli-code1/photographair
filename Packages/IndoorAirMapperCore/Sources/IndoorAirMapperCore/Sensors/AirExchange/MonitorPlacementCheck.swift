import Foundation
import simd

/// Where the CO2 monitor sits, read from its placed spot and the scanned room: how high it is, how far from the
/// nearest seat or bed, window or door, and supply vent, and what to change. The research report's placement
/// section: up off the floor (a table, desk, nightstand or dresser top counts, task b91), at least a metre from
/// where people sit or sleep, away from windows, doors and supply vents. A monitor near people also gets the
/// stricter breath screen (`AirExchangeScreening.Room.monitorNearPeople`).
public struct MonitorPlacementCheck: Codable, Equatable, Hashable, Sendable {
    public enum Advice: String, Codable, Sendable, CaseIterable {
        case fartherFromSeatOrBed
        /// Under 0.5 m: on a table or shelf (task b91). The stored name stays, so saved sessions read as before.
        case raiseToHeadHeight
        /// Over 2.2 m.
        case lowerToHeadHeight
        case fartherFromWindowOrDoor
        case fartherFromSupplyVent
        /// A file from a later build said something this build doesn't know: no line on the screen.
        case unknown

        public init(from decoder: any Decoder) throws {
            self = Advice(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public enum Verdict: Codable, Equatable, Hashable, Sendable {
        case fine
        /// In this order: people, height, windows and doors, supply vents.
        case advice([Advice])
        /// No placed spot to judge.
        case notPlaced
        /// A file from a later build had a verdict this build doesn't know.
        case unknown

        /// The file's shape, as Swift writes an enum with a value: `{"fine": {}}`, `{"advice": {"_0": [...]}}`.
        private enum Stored: Codable {
            case fine
            case advice([Advice])
            case notPlaced
        }

        public init(from decoder: any Decoder) throws {
            switch try? Stored(from: decoder) {
            case .fine: self = .fine
            case .advice(let advice): self = .advice(advice)
            case .notPlaced: self = .notPlaced
            case nil: self = .unknown
            }
        }

        public func encode(to encoder: any Encoder) throws {
            switch self {
            case .fine: try Stored.fine.encode(to: encoder)
            case .advice(let advice): try Stored.advice(advice).encode(to: encoder)
            case .notPlaced, .unknown: try Stored.notPlaced.encode(to: encoder)
            }
        }
    }

    /// From the scanned floor, or the height the person gave when the room has no floor.
    public var heightAboveFloorMeters: Double?
    public var nearestSeatOrBedMeters: Double?
    public var nearestWindowOrDoorMeters: Double?
    public var nearestSupplyVentMeters: Double?
    public var verdict: Verdict
    /// Within a metre of a seat or bed.
    public var monitorNearPeople: Bool
    /// Review 4 of task 132: how far the nearest place a person sits is, toilets included (`seatCategories`), for
    /// choosing where the sensor goes. Not saved: `nearestSeatOrBedMeters` and `monitorNearPeople`, which the fresh
    /// air estimate and the export read, keep the sampler guidance's seats (`breathScreenSeatCategories`).
    public var nearestSeatMeters: Double? = nil

    /// The saved fields, as before review 4 of task 132.
    private enum CodingKeys: String, CodingKey {
        case heightAboveFloorMeters, nearestSeatOrBedMeters, nearestWindowOrDoorMeters, nearestSupplyVentMeters, verdict, monitorNearPeople
    }

    /// Review 5 of task 132, m2: two checks are the same when their saved fields are, so a check saved and read back
    /// equals itself (`nearestSeatMeters` isn't saved).
    public static func == (lhs: MonitorPlacementCheck, rhs: MonitorPlacementCheck) -> Bool {
        lhs.heightAboveFloorMeters == rhs.heightAboveFloorMeters && lhs.nearestSeatOrBedMeters == rhs.nearestSeatOrBedMeters
            && lhs.nearestWindowOrDoorMeters == rhs.nearestWindowOrDoorMeters && lhs.nearestSupplyVentMeters == rhs.nearestSupplyVentMeters
            && lhs.verdict == rhs.verdict && lhs.monitorNearPeople == rhs.monitorNearPeople
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(heightAboveFloorMeters)
        hasher.combine(nearestSeatOrBedMeters)
        hasher.combine(nearestWindowOrDoorMeters)
        hasher.combine(nearestSupplyVentMeters)
        hasher.combine(verdict)
        hasher.combine(monitorNearPeople)
    }

    /// At least 1 m from a person: Aranet asks for it during calibration (Aranet help, "Calibration and its
    /// errors"); the UK Health and Safety Executive says over 50 cm. The stricter one.
    public static let minimumFromPeopleMeters = 1.0
    /// From a table top up to the wall spot (task b91). The sources favour head height (HSE; ASHRAE 55's seated
    /// head is 1.1 m), and the high end is the 2.2 m wall spot that gave the fewest odd readings among 23 Aranet4s
    /// (Honan et al. 2026), inside the 1.9 to 2.2 m the research favours (Vouriot et al. 2023). But a closed room's
    /// CO2 mixes within minutes, so a reading taken over hours reads the same air from a nightstand, table, desk or
    /// dresser top (about 0.5 to 0.8 m), and a table is where a sensor really sits. The floor and low shelves
    /// (under 0.5 m) still fail: `raiseToHeadHeight` keeps its stored name and now means "put it on a table or
    /// shelf". The name of this range is kept so nothing that reads it changes.
    public static let headHeightMeters = 0.5...2.2
    /// No source gives a distance from windows, doors or vents. A metre, judgment: the same as from people, and
    /// the same as the sampler guidance's "not suggested" distance from a door or a supply (docs/PLACEMENT-GUIDANCE.md).
    public static let minimumFromOpeningsMeters = 1.0
    public static let minimumFromSupplyMeters = 1.0
    /// Where people sit or sleep, by RoomPlan's categories: the set the sampler guidance reads, and (review 3 of task
    /// 132) a toilet, where a person sits too, so the sensor isn't put in their breath. For the advice, the aim and the
    /// spot choice only.
    public static var seatCategories: Set<String> { PlacementGeometry.seatCategories.union(["toilet"]) }
    /// Review 4 of task 132: the seats `nearestSeatOrBedMeters` and `monitorNearPeople` are measured from, as before
    /// (a sofa, chair or bed, docs/EXPORT-FORMAT.md), so the fresh air estimate and the export don't change.
    public static var breathScreenSeatCategories: Set<String> { PlacementGeometry.seatCategories }

    public static func check(position: CodableVector3?, statedHeightMeters: Double?, geometry: RoomGeometry?, vents: [HVACAnnotation]) -> MonitorPlacementCheck {
        guard let position, position.x.isFinite, position.y.isFinite, position.z.isFinite else {
            return MonitorPlacementCheck(heightAboveFloorMeters: statedHeightMeters, nearestSeatOrBedMeters: nil, nearestWindowOrDoorMeters: nil,
                                         nearestSupplyVentMeters: nil, verdict: .notPlaced, monitorNearPeople: false)
        }
        let point = position.simd
        let height = geometry?.floorY.map { Double(point.y - $0) } ?? statedHeightMeters
        let seats = geometry?.objects.filter(isSeatOrBed)
            .map { distance(from: point, toBox: $0.transform, size: $0.dimensions.simd) }.min()
        let breathSeats = geometry?.objects.filter { breathScreenSeatCategories.contains(seatCategory(of: $0)) }
            .map { distance(from: point, toBox: $0.transform, size: $0.dimensions.simd) }.min()
        let openings = geometry?.surfaces.filter(isWindowOrDoor)
            .map { distance(from: point, toBox: $0.transform, size: measuredSize(of: $0)) }.min()
        let supplies = vents.filter(isSupply).map { distance(from: point, toVent: $0) }.min()

        var advice: [Advice] = []
        if let seats, seats < minimumFromPeopleMeters { advice.append(.fartherFromSeatOrBed) }
        if let height {
            // In the scan's own precision: a spot the scan puts 2.2 m up reads 2.2000000477 as a Double, and is 2.2.
            let measured = Float(height)
            if measured < Float(headHeightMeters.lowerBound) { advice.append(.raiseToHeadHeight) }
            if measured > Float(headHeightMeters.upperBound) { advice.append(.lowerToHeadHeight) }
        }
        if let openings, openings < minimumFromOpeningsMeters { advice.append(.fartherFromWindowOrDoor) }
        if let supplies, supplies < minimumFromSupplyMeters { advice.append(.fartherFromSupplyVent) }
        return MonitorPlacementCheck(heightAboveFloorMeters: height, nearestSeatOrBedMeters: breathSeats, nearestWindowOrDoorMeters: openings,
                                     nearestSupplyVentMeters: supplies, verdict: advice.isEmpty ? .fine : .advice(advice),
                                     monitorNearPeople: breathSeats.map { $0 < minimumFromPeopleMeters } ?? false,
                                     nearestSeatMeters: seats)
    }

    /// Where people sit or sleep (task b89: the aim marker's zones read the same).
    static func isSeatOrBed(_ object: RoomObject) -> Bool {
        seatCategories.contains(seatCategory(of: object))
    }

    static func seatCategory(of object: RoomObject) -> String {
        object.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isWindowOrDoor(_ surface: RoomSurface) -> Bool {
        surface.kind == .door || surface.kind == .window || surface.kind == .opening
    }

    /// A door or window is measured flat, whatever thickness the scan gave it.
    static func measuredSize(of surface: RoomSurface) -> SIMD3<Float> {
        SIMD3(surface.dimensions.x, surface.dimensions.y, 0)
    }

    static func isSupply(_ vent: HVACAnnotation) -> Bool { vent.type == .supply }

    /// Half the grille's longer side: a vent is measured from its centre less this.
    static func halfLongerSide(of vent: HVACAnnotation) -> Double {
        max(vent.widthMeters ?? 0, vent.heightMeters ?? 0) / 2
    }

    /// To the grille's nearest edge, near enough: its centre less half its longer side (fix round 1, the review's
    /// note 16). A vent's own plane isn't fixed by its transform, so its rectangle isn't drawn exactly.
    static func distance(from point: SIMD3<Float>, toVent vent: HVACAnnotation) -> Double {
        max(Double(simd_distance(point, vent.transform.position)) - halfLongerSide(of: vent), 0)
    }

    /// From a point to a box centred on `transform` with full sizes `size` along its own axes (a flat box for a
    /// door or window), zero inside. The furniture designer draws inside this box, so the box is the nearest
    /// any part of the seat or bed can be.
    static func distance(from point: SIMD3<Float>, toBox transform: SpatialTransform, size: SIMD3<Float>) -> Double {
        let inverse = transform.simdMatrix.inverse
        let local4 = inverse * SIMD4<Float>(point, 1)
        let local = SIMD3<Float>(local4.x, local4.y, local4.z)
        let half = abs(size) / 2
        let outside = simd_max(abs(local) - half, SIMD3<Float>(repeating: 0))
        return Double(simd_length(outside))
    }
}
