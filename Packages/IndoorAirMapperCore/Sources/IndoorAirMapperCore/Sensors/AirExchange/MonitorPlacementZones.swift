import Foundation
import simd

/// Task b89: where the CO2 sensor shouldn't go, as shapes around seats and beds, windows and doors, and supply
/// vents. Every zone is exactly what `MonitorPlacementCheck.check` counts: a point lies in a zone of a kind exactly
/// when the check gives that kind's advice. No threshold of its own: the check's constants and its own measures.
/// Task b91: the zones are no longer drawn (the owner: "there are yellow blobs all over the room"); the camera
/// draws the good spots instead (`MonitorPlacementSpots`). The aim marker still reads the zones to name what it is
/// too close to ("A bit farther from the bed").
public struct MonitorPlacementZone: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        /// Where people sit or sleep.
        case people
        /// A window, a door, or an opening.
        case opening
        case supplyVent
    }

    /// What the zone is around, for the marker's symbol and its line.
    public enum Thing: String, Sendable, CaseIterable {
        case bed, sofa, chair, toilet, door, window, opening, supplyVent
    }

    public enum Shape: Equatable, Sendable {
        /// Every point closer than `reach` to a box centred on `transform` with full `size` along its own axes: the
        /// box grown by `reach` on every side, its edges and corners rounded with that radius. A door's or window's
        /// box is flat (size z is 0).
        case grownBox(transform: SpatialTransform, size: SIMD3<Float>, reach: Double)
        /// Every point closer than `reach` to a ball of radius `core` around `center`: a vent, measured from its
        /// centre less half its longer side.
        case grownBall(center: SIMD3<Float>, core: Double, reach: Double)
    }

    /// The zone's shape as a rounded box or a ball, from the shape alone (fix round 1 of task b89: tested against the
    /// check). Not drawn since task b91.
    public enum Drawing: Equatable, Sendable {
        /// A box of full `size` centred on `transform`, its edges and corners rounded with `cornerRadius`: the
        /// zone's box grown by the reach on every side, rounded by the reach.
        case roundedBox(transform: SpatialTransform, size: SIMD3<Float>, cornerRadius: Float)
        case sphere(center: SIMD3<Float>, radius: Float)
    }

    /// The object's, surface's, or vent's ID.
    public var id: UUID
    public var kind: Kind
    public var thing: Thing
    public var shape: Shape

    public init(id: UUID, kind: Kind, thing: Thing, shape: Shape) {
        self.id = id
        self.kind = kind
        self.thing = thing
        self.shape = shape
    }

    public var reach: Double {
        switch shape {
        case .grownBox(_, _, let reach), .grownBall(_, _, let reach): return reach
        }
    }

    /// The ball's whole radius; for a box, the reach.
    public var outerRadius: Double {
        switch shape {
        case .grownBox(_, _, let reach): return reach
        case .grownBall(_, let core, let reach): return core + reach
        }
    }

    public var drawing: Drawing {
        switch shape {
        case .grownBox(let transform, let size, let reach):
            let grow = Float(reach)
            return .roundedBox(transform: transform, size: abs(size) + SIMD3(repeating: grow * 2), cornerRadius: grow)
        case .grownBall(let center, let core, let reach):
            return .sphere(center: center, radius: Float(core + reach))
        }
    }

    /// The check's own measure for this kind of thing.
    public func distance(to point: SIMD3<Float>) -> Double {
        switch shape {
        case .grownBox(let transform, let size, _):
            return MonitorPlacementCheck.distance(from: point, toBox: transform, size: size)
        case .grownBall(let center, let core, _):
            return max(Double(simd_distance(point, center)) - core, 0)
        }
    }

    /// Strictly closer than the reach, as the check counts it.
    public func contains(_ point: SIMD3<Float>) -> Bool {
        distance(to: point) < reach
    }
}

/// What the aim marker shows for the point in the middle of the screen.
public struct MonitorAim: Equatable, Sendable {
    public enum Look: Equatable, Sendable {
        case good
        /// Task b91: over the one spot marked when no top passes every rule.
        case bestInRoom
        /// The first piece of the check's advice.
        case advice(MonitorPlacementCheck.Advice)
    }

    public var look: Look
    /// The same check that runs after the reading, on the aimed point.
    public var check: MonitorPlacementCheck
    /// The zone the first piece of advice is about, the nearest of its kind to the aim; nil for a good spot and for
    /// height.
    public var nearestZoneID: UUID?
    /// An SF Symbol name for the marker.
    public var symbol: String
    /// The short line under the marker, and its VoiceOver label.
    public var line: String

    /// Task 104: the guide's simulator harness makes up aims for its phases.
    public init(look: Look, check: MonitorPlacementCheck, nearestZoneID: UUID?, symbol: String, line: String) {
        self.look = look
        self.check = check
        self.nearestZoneID = nearestZoneID
        self.symbol = symbol
        self.line = line
    }

    /// Green with a checkmark: a good spot, or the best spot in the room.
    public var isGood: Bool {
        switch look {
        case .good, .bestInRoom: return true
        case .advice: return false
        }
    }

    /// Fix round 1 of task b89: a good spot is information; a nudge to move is worth knowing, as on the CO2 page.
    public var messageKind: MessageKind {
        isGood ? AppMessage.annotateSensorSpotGood.kind : AppMessage.annotateSensorSpotMove.kind
    }

    /// The marker looks the same: the check's distances may differ, so the screen needn't redraw.
    public func showsTheSame(as other: MonitorAim?) -> Bool {
        guard let other else { return false }
        return look == other.look && nearestZoneID == other.nearestZoneID && symbol == other.symbol && line == other.line
    }
}

/// The zones of one room and its vents, and its good spots, made once per placing visit.
public struct MonitorPlacementZones: Equatable, Sendable {
    public private(set) var zones: [MonitorPlacementZone]
    /// Task b91: what the camera draws, the good patches on furniture tops or the one marked spot.
    public private(set) var spots: MonitorPlacementSpots
    private let geometry: RoomGeometry?
    private let vents: [HVACAnnotation]

    public init(geometry: RoomGeometry?, vents: [HVACAnnotation]) {
        self.geometry = geometry
        self.vents = vents
        var zones: [MonitorPlacementZone] = []
        for object in geometry?.objects ?? [] where MonitorPlacementCheck.isSeatOrBed(object) {
            zones.append(MonitorPlacementZone(
                id: object.id, kind: .people, thing: Self.thing(ofSeat: object),
                shape: .grownBox(transform: object.transform, size: object.dimensions.simd, reach: MonitorPlacementCheck.minimumFromPeopleMeters)
            ))
        }
        for surface in geometry?.surfaces ?? [] where MonitorPlacementCheck.isWindowOrDoor(surface) {
            zones.append(MonitorPlacementZone(
                id: surface.id, kind: .opening, thing: Self.thing(ofOpening: surface),
                shape: .grownBox(transform: surface.transform, size: MonitorPlacementCheck.measuredSize(of: surface), reach: MonitorPlacementCheck.minimumFromOpeningsMeters)
            ))
        }
        for vent in vents where MonitorPlacementCheck.isSupply(vent) {
            zones.append(MonitorPlacementZone(
                id: vent.id, kind: .supplyVent, thing: .supplyVent,
                shape: .grownBall(center: vent.transform.position, core: MonitorPlacementCheck.halfLongerSide(of: vent), reach: MonitorPlacementCheck.minimumFromSupplyMeters)
            ))
        }
        self.zones = zones
        spots = MonitorPlacementSpots.find(geometry: geometry, vents: vents)
    }

    /// Task 108: the same zones with the spots as the camera draws them, on the live tops (`MonitorSpotLiveTops.shown`).
    public func showing(_ spots: MonitorPlacementSpots) -> MonitorPlacementZones {
        var zones = self
        zones.spots = spots
        return zones
    }

    /// The marker's verdict for the aimed point, nil when there's no point to judge. Runs the same check as after
    /// the reading, with no stated height: a room without a floor judges no height. Over the one marked spot of a
    /// room where no top passes (task b91), it says so, whatever the check gives there. A point that passes off the
    /// drawn green and off the marked spot gets no verdict (review S5 of task 104).
    /// Task 135, fix round 1 (m6): `refusedPatches` are the patches whose spot the guide refuses (no room for the
    /// whole sensor, or a top too low or too high): their green judges as off the green, with no verdict, so the
    /// marker never says "Good spot" where the guide won't lead.
    public func aim(at point: SIMD3<Float>?, refusedPatches: Set<Int> = []) -> MonitorAim? {
        guard let point, point.x.isFinite, point.y.isFinite, point.z.isFinite else { return nil }
        let check = MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: geometry, vents: vents)
        let first: MonitorPlacementCheck.Advice?
        switch check.verdict {
        case .fine: first = nil
        // Task 122 (the owner's living room, build 101: the line flipped every second or two between "A bit farther
        // from the sofa", "... the bed", "... the chair", "... the door" and "Put it on a table or shelf" as the aim
        // crossed the floor): too low or too high is said first. On the floor or a seat, what to do is to put it on
        // a table or shelf, wherever the sofa is.
        case .advice(let advice):
            first = advice.first { $0 == .raiseToHeadHeight || $0 == .lowerToHeadHeight } ?? advice.first { $0 != .unknown }
        case .notPlaced, .unknown: return nil
        }
        if first != nil, spots.fallback?.contains(point) == true {
            return MonitorAim(look: .bestInRoom, check: check, nearestZoneID: nil,
                              symbol: SensorSpotText.goodSymbol, line: SensorSpotText.bestInRoom)
        }
        guard let first else {
            // Review S5 of task 104: green with a check mark only where green is drawn. A point that passes the check
            // off every patch (a sink's basin, a patch too small for the sensor, a top the scan didn't see) gets no
            // verdict, so the marker and the green never disagree. A room with nothing drawn judges as before.
            // Task 108: green waiting for its live top counts too, so nothing gets a check mark before it shows.
            if spots.hasGreen, spots.fallback?.contains(point) != true,
               !spots.patches.indices.contains(where: { !refusedPatches.contains($0) && spots.patches[$0].rectangles.contains { $0.contains(point) } }) {
                return nil
            }
            return MonitorAim(look: .good, check: check, nearestZoneID: nil,
                              symbol: SensorSpotText.goodSymbol, line: SensorSpotText.good)
        }
        let kind = Self.kind(of: first)
        let nearest = kind.flatMap { kind in
            zones.filter { $0.kind == kind && $0.contains(point) }.min { $0.distance(to: point) < $1.distance(to: point) }
        }
        let look = MonitorAim.Look.advice(first)
        return MonitorAim(look: look, check: check, nearestZoneID: nearest?.id,
                          symbol: SensorSpotText.symbol(for: look, thing: nearest?.thing), line: SensorSpotText.line(for: look, thing: nearest?.thing))
    }

    /// Nil for height advice: no zone is about height.
    private static func kind(of advice: MonitorPlacementCheck.Advice) -> MonitorPlacementZone.Kind? {
        switch advice {
        case .fartherFromSeatOrBed: return .people
        case .fartherFromWindowOrDoor: return .opening
        case .fartherFromSupplyVent: return .supplyVent
        case .raiseToHeadHeight, .lowerToHeadHeight, .unknown: return nil
        }
    }

    private static func thing(ofSeat object: RoomObject) -> MonitorPlacementZone.Thing {
        switch MonitorPlacementCheck.seatCategory(of: object) {
        case "bed": return .bed
        case "sofa": return .sofa
        case "toilet": return .toilet
        default: return .chair
        }
    }

    private static func thing(ofOpening surface: RoomSurface) -> MonitorPlacementZone.Thing {
        switch surface.kind {
        case .door: return .door
        case .window: return .window
        case .opening, .wall, .floor: return .opening
        }
    }
}

/// Task b89: the short line under the aim marker while the CO2 sensor is placed, and its symbol. The owner
/// (2026-11-07): "well there can be text like place here!! or there or how bout moving it". The line is also the
/// marker's VoiceOver label (`AppMessage.annotateSensorSpotGood` and `annotateSensorSpotMove`).
public enum SensorSpotText {
    /// Task 104, the guide's first version: shortened and VoiceOver only; on the screen the check mark says it.
    public static let good = "Good spot"
    /// Task b91: over the one spot marked when no top passes every rule, so the person is never left with nowhere.
    public static let bestInRoom = "Best spot in this room"
    /// Task b91: under 0.5 m. A table top is high enough now, so the floor and a low shelf say where to go.
    public static let higher = "Put it on a table or shelf"
    public static let lower = "A little lower"
    public static let goodSymbol = "checkmark"

    public static func fartherFrom(_ thing: MonitorPlacementZone.Thing) -> String {
        switch thing {
        case .bed: return "A bit farther from the bed"
        case .sofa: return "A bit farther from the sofa"
        case .chair: return "A bit farther from the chair"
        case .toilet: return "A bit farther from the toilet"
        case .door: return "Farther from the door"
        case .window: return "Farther from the window"
        case .opening: return "Farther from the opening"
        case .supplyVent: return "Farther from the vent"
        }
    }

    /// `thing` is the zone the aim sits in; without one (never from the check), the kind's usual thing.
    public static func line(for look: MonitorAim.Look, thing: MonitorPlacementZone.Thing?) -> String {
        switch look {
        case .good: return good
        case .bestInRoom: return bestInRoom
        case .advice(let advice):
            switch advice {
            case .fartherFromSeatOrBed, .fartherFromWindowOrDoor, .fartherFromSupplyVent:
                return fartherFrom(thing ?? usualThing(for: advice))
            case .raiseToHeadHeight: return higher
            case .lowerToHeadHeight: return lower
            case .unknown: return good
            }
        }
    }

    public static func symbol(for look: MonitorAim.Look, thing: MonitorPlacementZone.Thing?) -> String {
        switch look {
        case .good, .bestInRoom: return goodSymbol
        case .advice(let advice):
            switch advice {
            case .fartherFromSeatOrBed, .fartherFromWindowOrDoor, .fartherFromSupplyVent:
                return symbol(of: thing ?? usualThing(for: advice))
            case .raiseToHeadHeight: return "arrow.up"
            case .lowerToHeadHeight: return "arrow.down"
            case .unknown: return goodSymbol
            }
        }
    }

    private static func usualThing(for advice: MonitorPlacementCheck.Advice) -> MonitorPlacementZone.Thing {
        switch advice {
        case .fartherFromSeatOrBed: return .chair
        case .fartherFromWindowOrDoor: return .window
        case .fartherFromSupplyVent, .raiseToHeadHeight, .lowerToHeadHeight, .unknown: return .supplyVent
        }
    }

    public static func symbol(of thing: MonitorPlacementZone.Thing) -> String {
        switch thing {
        case .bed: return "bed.double.fill"
        case .sofa: return "sofa.fill"
        case .chair: return "chair.fill"
        case .toilet: return "toilet.fill"
        case .door, .opening: return "door.left.hand.open"
        case .window: return "window.vertical.closed"
        case .supplyVent: return "wind"
        }
    }

    /// Every line that asks to move the sensor.
    public static var moveTexts: [String] {
        [higher, lower] + MonitorPlacementZone.Thing.allCases.map(fartherFrom)
    }

    /// Every green line.
    public static var goodTexts: [String] { [good, bestInRoom] }

    /// Every line.
    public static var allTexts: [String] { goodTexts + moveTexts }
}
