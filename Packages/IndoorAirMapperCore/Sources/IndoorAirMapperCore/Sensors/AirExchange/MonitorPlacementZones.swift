import Foundation
import simd

/// Task b89: where the CO2 sensor shouldn't go, as shapes the camera draws while the person places it, and the
/// head-height band. Every zone is exactly what `MonitorPlacementCheck.check` counts, so the picture and the check
/// never disagree: a point lies in a zone of a kind exactly when the check gives that kind's advice, and in the band
/// exactly when the check says nothing about its height. No threshold of its own: the check's constants and its
/// own measures.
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
        case bed, sofa, chair, door, window, opening, supplyVent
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

    /// What the camera draws, from the shape alone (fix round 1: the drawn sizes live here and are tested against
    /// the check; the renderer reads only these).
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

/// Head height or a little above, as a stripe on every wall.
public struct MonitorHeadHeightBand: Equatable, Sendable {
    /// One wall's part of the band: a rectangle in the wall's own plane, centred on `transform`, facing the way the
    /// wall faces.
    public struct Strip: Equatable, Sendable {
        public var wallID: UUID
        public var transform: SpatialTransform
        public var width: Float
        public var height: Float
    }

    /// The check's floor (`RoomGeometry.floorY`).
    public var floorY: Float
    public var lowY: Float
    public var highY: Float
    public var strips: [Strip]

    /// The check's own test of a height: in the band exactly when the check says nothing about height.
    public func contains(y: Float) -> Bool {
        let height = Double(y - floorY)
        return height >= MonitorPlacementCheck.headHeightMeters.lowerBound && height <= MonitorPlacementCheck.headHeightMeters.upperBound
    }
}

/// What the aim marker shows for the point in the middle of the screen.
public struct MonitorAim: Equatable, Sendable {
    public enum Look: Equatable, Sendable {
        case good
        /// The first piece of the check's advice.
        case advice(MonitorPlacementCheck.Advice)
    }

    public var look: Look
    /// The same check that runs after the reading, on the aimed point.
    public var check: MonitorPlacementCheck
    /// The zone the aim sits in for the first piece of advice, drawn a little stronger.
    public var strongZoneID: UUID?
    /// The head-height band is drawn a little stronger when the first advice is about height.
    public var bandIsStrong: Bool
    /// An SF Symbol name for the marker.
    public var symbol: String
    /// The short line under the marker, and its VoiceOver label.
    public var line: String

    public var isGood: Bool { look == .good }

    /// Fix round 1: a good spot is information; a nudge to move is worth knowing, as on the CO2 page.
    public var messageKind: MessageKind {
        isGood ? AppMessage.annotateSensorSpotGood.kind : AppMessage.annotateSensorSpotMove.kind
    }

    /// The marker and the zones look the same: the check's distances may differ, so the screen needn't redraw.
    public func showsTheSame(as other: MonitorAim?) -> Bool {
        guard let other else { return false }
        return look == other.look && strongZoneID == other.strongZoneID && bandIsStrong == other.bandIsStrong
            && symbol == other.symbol && line == other.line
    }
}

/// The zones of one room and its vents, made once per placing visit.
public struct MonitorPlacementZones: Equatable, Sendable {
    public private(set) var zones: [MonitorPlacementZone]
    public private(set) var band: MonitorHeadHeightBand?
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
        band = geometry.flatMap(Self.band(in:))
    }

    /// The marker's verdict for the aimed point, nil when there's no point to judge. Runs the same check as after
    /// the reading, with no stated height: a room without a floor judges no height.
    public func aim(at point: SIMD3<Float>?) -> MonitorAim? {
        guard let point, point.x.isFinite, point.y.isFinite, point.z.isFinite else { return nil }
        let check = MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: geometry, vents: vents)
        let first: MonitorPlacementCheck.Advice?
        switch check.verdict {
        case .fine: first = nil
        case .advice(let advice): first = advice.first { $0 != .unknown }
        case .notPlaced, .unknown: return nil
        }
        guard let first else {
            return MonitorAim(look: .good, check: check, strongZoneID: nil, bandIsStrong: false,
                              symbol: SensorSpotText.goodSymbol, line: SensorSpotText.good)
        }
        let kind = Self.kind(of: first)
        let strong = kind.flatMap { kind in
            zones.filter { $0.kind == kind && $0.contains(point) }.min { $0.distance(to: point) < $1.distance(to: point) }
        }
        let look = MonitorAim.Look.advice(first)
        return MonitorAim(look: look, check: check, strongZoneID: strong?.id, bandIsStrong: kind == nil,
                          symbol: SensorSpotText.symbol(for: look, thing: strong?.thing), line: SensorSpotText.line(for: look, thing: strong?.thing))
    }

    /// Nil for height advice: that one is the band.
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

    /// The band on every upright wall, cut to the wall's own height. None without the check's floor.
    private static func band(in geometry: RoomGeometry) -> MonitorHeadHeightBand? {
        guard let floorY = geometry.floorY else { return nil }
        let lowY = floorY + Float(MonitorPlacementCheck.headHeightMeters.lowerBound)
        let highY = floorY + Float(MonitorPlacementCheck.headHeightMeters.upperBound)
        var strips: [MonitorHeadHeightBand.Strip] = []
        for wall in geometry.surfaces where wall.kind == .wall {
            let matrix = wall.transform.simdMatrix
            let upColumn = matrix.columns.1
            let upLength = simd_length(SIMD3(upColumn.x, upColumn.y, upColumn.z))
            // Only a wall that stands upright carries a level stripe.
            guard upLength > 0, upColumn.y / upLength > 0.9 else { continue }
            let up = SIMD3(upColumn.x, upColumn.y, upColumn.z) / upLength
            let heights = wall.worldCorners.map(\.y)
            guard let wallLow = heights.min(), let wallHigh = heights.max() else { continue }
            let low = max(lowY, wallLow)
            let high = min(highY, wallHigh)
            guard high > low else { continue }
            let center = wall.transform.position
            let middle = center + up * (((low + high) / 2 - center.y) / up.y)
            var stripMatrix = matrix
            stripMatrix.columns.3 = SIMD4(middle, 1)
            guard let transform = try? SpatialTransform(validating: stripMatrix) else { continue }
            strips.append(MonitorHeadHeightBand.Strip(wallID: wall.id, transform: transform, width: abs(wall.dimensions.x), height: (high - low) / up.y))
        }
        return MonitorHeadHeightBand(floorY: floorY, lowY: lowY, highY: highY, strips: strips)
    }
}

/// Task b89: the short line under the aim marker while the CO2 sensor is placed, and its symbol. The owner
/// (2026-11-07): "well there can be text like place here!! or there or how bout moving it". The line is also the
/// marker's VoiceOver label (`AppMessage.annotateSensorSpotGood` and `annotateSensorSpotMove`).
public enum SensorSpotText {
    public static let good = "Good spot, place it here"
    public static let higher = "A little higher"
    public static let lower = "A little lower"
    public static let goodSymbol = "checkmark"

    public static func fartherFrom(_ thing: MonitorPlacementZone.Thing) -> String {
        switch thing {
        case .bed: return "A bit farther from the bed"
        case .sofa: return "A bit farther from the sofa"
        case .chair: return "A bit farther from the chair"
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
        case .good: return goodSymbol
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
        case .door, .opening: return "door.left.hand.open"
        case .window: return "window.vertical.closed"
        case .supplyVent: return "wind"
        }
    }

    /// Every line that asks to move the sensor.
    public static var moveTexts: [String] {
        [higher, lower] + MonitorPlacementZone.Thing.allCases.map(fartherFrom)
    }

    /// Every line.
    public static var allTexts: [String] { [good] + moveTexts }
}
