import Foundation
import simd

/// Which way a suggested sampler should face, and why, in plain words.
public struct PlacementFacingAdvice: Codable, Equatable, Sendable {
    public enum Rule: String, Codable, Sendable {
        case towardPeople
    }

    /// The turn about world up from +Z that points the front (local +Z) the suggested way: the front
    /// points along (sin yaw, 0, cos yaw). Nil when no facing is suggested.
    public var yawRadians: Float?
    /// One plain sentence, for the row of the suggestion and for "Why here?".
    public var sentence: String
    /// The measured values the facing looked at, one plain sentence each, for "Why here?".
    public var measured: [String]
    /// Rules given up because no facing met them all, in the order they were given up.
    public var rulesGivenUp: [Rule]
}

/// Guidance version 4, "Which way the sampler faces" (docs/PLACEMENT-GUIDANCE.md). Every number
/// comes from the guidance table.
///
/// - Apollo (air in through the grille on its logo face, its front): the front faces the seats' middle, or the middle of
///   the floor inside the walls without seats. It is turned in steps, the smaller turn first, until
///   nothing is closer than the clearance in front, no supply within reach is within the half angle
///   of the front, and no wall is closer than the back clearance behind it. "Toward the people"
///   holds while the front stays within `facingPeopleHalfAngleDegrees` of that direction; if no
///   such facing meets the rest, that rule is given up.
/// - AerosolSense (air in at the top): the side a person works at (its front) faces the free floor,
///   so it can be reached; the direction does not change what it samples.
/// - OOTA and Other: no facing. Which way an OOTA's intake should face is not known yet
///   (docs/OOTA-SAMPLER.md), so it gets the generic answer of a type without measurements.
enum PlacementFacing {
    private static let degree = Float.pi / 180
    /// How far the "free in front" and "behind it" values are measured, and in what steps.
    private static let measureReachMeters: Float = 2.0
    private static let measureStepMeters: Float = 0.05
    /// Directions closer than this to straight up give no facing.
    private static let minimumHorizontalMeters: Float = 0.1
    private static let middleGridSpacingMeters: Float = 0.25

    static func advise(intake: SIMD3<Float>, supportingObjectID: UUID?, samplerKind: String?, room: PlacementGeometry, guidance g: PlacementGuidance) -> PlacementFacingAdvice {
        switch SamplerCatalog.kind(forSamplerType: samplerKind) {
        case .oota, .other:
            return PlacementFacingAdvice(yawRadians: nil, sentence: "No facing is suggested for this sampler type.", measured: [], rulesGivenUp: [])
        case .aerosolSense:
            return aerosolSense(intake: intake, supportingObjectID: supportingObjectID, room: room, g)
        case .apollo:
            return apollo(intake: intake, supportingObjectID: supportingObjectID, room: room, g)
        }
    }

    // MARK: Apollo

    private static func apollo(intake: SIMD3<Float>, supportingObjectID: UUID?, room: PlacementGeometry, _ g: PlacementGuidance) -> PlacementFacingAdvice {
        let seats = room.seats.map(\.center)
        let target: (point: SIMD2<Float>, words: String)?
        if !seats.isEmpty {
            let sum = seats.reduce(SIMD3<Float>(repeating: 0), +) / Float(seats.count)
            target = (SIMD2(sum.x, sum.z), "the seats")
        } else {
            target = middleOfFloor(in: room).map { ($0, "the middle of the room") }
        }
        let desired = target.flatMap { yaw(from: intake, to: $0.point) }
        // Task 143 (store audit pass 12): a vent whose type isn't set may be a supply, as the supply stream rule takes it
        // (audit H14); a supply with a wall between blows elsewhere.
        let supplies = room.vents
            .filter { $0.type == .supply || $0.type == .unknown }
            .filter { simd_distance($0.position, intake) <= Float(g.facingSupplyReachMeters) && !isAWallBetween($0.position, intake, room: room) }
        let fit = PlacementFacingFit(supportingObjectID: supportingObjectID, samplerKind: "Apollo", room: room)

        func problem(_ yaw: Float) -> Problem? {
            if let fit, !fit.fits(at: intake, yaw: yaw) { return .overhang }
            if frontBlocked(intake: intake, yaw: yaw, supportingObjectID: supportingObjectID, room: room, g) { return .front }
            if let supply = supplies.first(where: { angleOff(yaw, toward: $0.position, from: intake).map { $0 <= Float(g.facingSupplyHalfAngleDegrees) * degree } ?? false }) {
                return .supply(supply.name)
            }
            if backBlocked(intake: intake, yaw: yaw, room: room, g) { return .back }
            return nil
        }

        let start = desired ?? 0
        let firstProblem = problem(start)
        let peopleLimit = Float(g.facingPeopleHalfAngleDegrees) * degree
        let options = turns(g, from: start, fit: fit)
        var chosen: Float?
        var givenUp: [PlacementFacingAdvice.Rule] = []
        if desired != nil {
            chosen = options.first { abs($0) <= peopleLimit + 1e-4 && problem(start + $0) == nil }.map { normalized(start + $0) }
        }
        if chosen == nil {
            if desired != nil { givenUp = [.towardPeople] }
            chosen = options.first { problem(start + $0) == nil }.map { normalized(start + $0) }
        }
        // Task 143: on a top the device is always turned so it sits fully on it, even where no turn meets the rest, so
        // the ghost and Place Here never set it over the edge.
        if chosen == nil, let fit, let turn = options.first(where: { fit.fits(at: intake, yaw: start + $0) }) {
            let yaw = normalized(start + turn)
            return PlacementFacingAdvice(
                yawRadians: yaw,
                sentence: "Set it so it sits fully on the top. No direction there has \(meters(g.facingFrontClearanceMeters)) m free in front, so give its front as much room as you can.",
                measured: measuredValues(intake: intake, yaw: yaw, supplies: supplies, supportingObjectID: supportingObjectID, room: room, g),
                rulesGivenUp: desired != nil ? [.towardPeople] : []
            )
        }

        var measured: [String] = []
        if let target, let yaw = chosen, let off = angleOff(yaw, toward: SIMD3(target.point.x, intake.y, target.point.y), from: intake) {
            measured.append("\(target.words.prefix(1).uppercased() + target.words.dropFirst()) \(target.words == "the seats" ? "are" : "is") \(Int((off / degree).rounded())) degrees off the front.")
        }
        if let yaw = chosen {
            measured += measuredValues(intake: intake, yaw: yaw, supplies: supplies, supportingObjectID: supportingObjectID, room: room, g)
        }

        guard let yaw = chosen else {
            return PlacementFacingAdvice(yawRadians: nil, sentence: "No direction has \(meters(g.facingFrontClearanceMeters)) m free in front, so no facing is suggested. Turn it so its front has room.", measured: measured, rulesGivenUp: givenUp)
        }
        let sentence: String
        if !givenUp.isEmpty {
            sentence = "Front toward the free side. The rule to face \(target?.words ?? "the people") was given up, because every direction toward them is blocked, too close to a wall, or in the air stream of a supply vent."
        } else if let target, let desired {
            let turn = abs(normalized(yaw - desired))
            if turn < 1e-3 || firstProblem == nil {
                sentence = "Front toward \(target.words)."
            } else {
                let amount = turn <= Float(g.facingTurnStepDegrees * 2) * degree + 1e-4 ? "turned a little" : "turned"
                sentence = "Front toward \(target.words), \(amount) \(reason(firstProblem, g))."
            }
        } else {
            sentence = "Front toward the free side."
        }
        return PlacementFacingAdvice(yawRadians: yaw, sentence: sentence, measured: measured, rulesGivenUp: givenUp)
    }

    private enum Problem: Equatable {
        case front, back, supply(String), overhang
    }

    private static func reason(_ problem: Problem?, _ g: PlacementGuidance) -> String {
        switch problem {
        case .front: return "so nothing is closer than \(meters(g.facingFrontClearanceMeters)) m in front of it"
        case .back: return "so its back is not against a wall"
        case .supply(let name): return "away from \(name)"
        case .overhang: return "so it sits fully on the top"
        case nil: return ""
        }
    }

    // MARK: AerosolSense

    private static func aerosolSense(intake: SIMD3<Float>, supportingObjectID: UUID?, room: PlacementGeometry, _ g: PlacementGuidance) -> PlacementFacingAdvice {
        let desired = middleOfFloor(in: room).flatMap { yaw(from: intake, to: $0) } ?? 0
        let fit = PlacementFacingFit(supportingObjectID: supportingObjectID, samplerKind: "AerosolSense", room: room)
        let options = turns(g, from: desired, fit: fit)
        func fits(_ yaw: Float) -> Bool { fit?.fits(at: intake, yaw: yaw) ?? true }
        let chosen = options.first { fits(desired + $0) && !frontBlocked(intake: intake, yaw: desired + $0, supportingObjectID: supportingObjectID, room: room, g) }.map { normalized(desired + $0) }
        let note = "The direction does not change what it samples, because the air goes in at the top."
        // Task 143: on a top it is turned to sit fully on it even when no side has room to work at it.
        if chosen == nil, fit != nil, let turn = options.first(where: { fits(desired + $0) }) {
            let yaw = normalized(desired + turn)
            return PlacementFacingAdvice(
                yawRadians: yaw,
                sentence: "Set it so it sits fully on the top. No side has room to work at it. \(note)",
                measured: [freeInFrontSentence(intake: intake, yaw: yaw, supportingObjectID: supportingObjectID, room: room, g)],
                rulesGivenUp: []
            )
        }
        guard let yaw = chosen else {
            return PlacementFacingAdvice(yawRadians: nil, sentence: "No side has room to work at it. \(note)", measured: [], rulesGivenUp: [])
        }
        return PlacementFacingAdvice(
            yawRadians: yaw,
            sentence: "The side you work at faces the open floor, so you can reach it. \(note)",
            measured: [freeInFrontSentence(intake: intake, yaw: yaw, supportingObjectID: supportingObjectID, room: room, g)],
            rulesGivenUp: []
        )
    }

    // MARK: Geometry

    /// The middle of the floor outline, or the grid point inside the walls nearest to it when the
    /// middle itself is outside them (an L-shaped room).
    static func middleOfFloor(in room: PlacementGeometry) -> SIMD2<Float>? {
        guard let center = room.outlineCenter else { return nil }
        if room.isInsideWalls(SIMD3(center.x, room.floorY, center.y)) { return center }
        return room.footprint?.gridPoints(spacing: middleGridSpacingMeters)
            .filter { room.isInsideWalls(SIMD3($0.x, room.floorY, $0.y)) }
            .min { simd_distance($0, center) < simd_distance($1, center) }
    }

    /// 0, +step, -step, +2 steps, ... up to half a turn: the smaller turn first, left before right.
    private static func turns(_ g: PlacementGuidance) -> [Float] {
        let step = Float(g.facingTurnStepDegrees) * degree
        guard step > 0 else { return [0] }
        // A little slack, so 12 steps of 15 degrees reach half a turn despite rounding.
        let count = Int((Float.pi / step + 1e-3).rounded(.down))
        var result: [Float] = [0]
        for index in 1...max(count, 1) {
            result.append(Float(index) * step)
            if Float(index) * step < .pi - 1e-4 { result.append(-Float(index) * step) }
        }
        return result
    }

    /// Task 143: the turns of `turns(_:)` from `start`, and on a top also the four turns that set the device square with
    /// the top's sides (a top turned in the room is seldom at a whole step from `start`, and on a narrow top only the
    /// square turns fit), all in order of size, the smaller first; equal turns keep the order of `turns(_:)`.
    private static func turns(_ g: PlacementGuidance, from start: Float, fit: PlacementFacingFit?) -> [Float] {
        var all = turns(g)
        for square in fit?.squareYaws ?? [] {
            let turn = normalized(square - start)
            if !all.contains(where: { abs(normalized($0 - turn)) < 1e-4 }) { all.append(turn) }
        }
        return all.enumerated().sorted { lhs, rhs in
            let a = abs(lhs.element), b = abs(rhs.element)
            return abs(a - b) > 1e-5 ? a < b : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Task 143: a wall other than the vent's own stands between `vent` and `point`, seen from above.
    private static func isAWallBetween(_ vent: SIMD3<Float>, _ point: SIMD3<Float>, room: PlacementGeometry) -> Bool {
        let from = SIMD2(vent.x, vent.z), to = SIMD2(point.x, point.z)
        return room.wallFeet.contains { $0.distance(to: from) > PlacementAirWay.ownWallMeters && $0.isCrossed(from: from, to: to) }
    }

    private static func front(_ yaw: Float) -> SIMD3<Float> { SIMD3(sin(yaw), 0, cos(yaw)) }

    private static func yaw(from intake: SIMD3<Float>, to point: SIMD2<Float>) -> Float? {
        let offset = SIMD2(point.x - intake.x, point.y - intake.z)
        guard simd_length(offset) >= minimumHorizontalMeters else { return nil }
        return atan2(offset.x, offset.y)
    }

    /// The angle between the front and the horizontal direction to `point`, nil when it is straight above.
    private static func angleOff(_ yaw: Float, toward point: SIMD3<Float>, from intake: SIMD3<Float>) -> Float? {
        guard let toward = self.yaw(from: intake, to: SIMD2(point.x, point.z)) else { return nil }
        return abs(normalized(toward - yaw))
    }

    static func normalized(_ angle: Float) -> Float {
        var value = angle.truncatingRemainder(dividingBy: 2 * .pi)
        if value > .pi { value -= 2 * .pi }
        if value <= -.pi { value += 2 * .pi }
        return value
    }

    private static func frontBlocked(intake: SIMD3<Float>, yaw: Float, length: Float? = nil, supportingObjectID: UUID?, room: PlacementGeometry, _ g: PlacementGuidance) -> Bool {
        blocked(from: intake, to: intake + front(yaw) * (length ?? Float(g.facingFrontClearanceMeters)), supportingObjectID: supportingObjectID, room: room, objectsAndWindows: true)
    }

    private static func backBlocked(intake: SIMD3<Float>, yaw: Float, length: Float? = nil, room: PlacementGeometry, _ g: PlacementGuidance) -> Bool {
        blocked(from: intake, to: intake - front(yaw) * (length ?? Float(g.facingBackClearanceMeters)), supportingObjectID: nil, room: room, objectsAndWindows: false)
    }

    /// Walls always; windows and furniture (other than what it stands on) for the front. The end of
    /// the segment must also lie inside the walls, which catches a gap in a partly scanned wall.
    private static func blocked(from start: SIMD3<Float>, to end: SIMD3<Float>, supportingObjectID: UUID?, room: PlacementGeometry, objectsAndWindows: Bool) -> Bool {
        if !room.isInsideWalls(end) { return true }
        if room.wallCorners.contains(where: { SpatialMath.segmentIntersection(from: start, to: end, rectangleCorners: $0) != nil }) { return true }
        guard objectsAndWindows else { return false }
        if room.openings.contains(where: { $0.kind == .window && SpatialMath.segmentIntersection(from: start, to: end, rectangleCorners: $0.corners) != nil }) { return true }
        return room.objects.contains { $0.object.id != supportingObjectID && PlacementObjectGeometry.segmentEntersBox(from: start, to: end, object: $0) }
    }

    private static func freeLength(_ isBlocked: (Float) -> Bool) -> Float? {
        var length = measureStepMeters
        while length <= measureReachMeters + 1e-4 {
            if isBlocked(length) { return length - measureStepMeters }
            length += measureStepMeters
        }
        return nil
    }

    private static func freeInFrontSentence(intake: SIMD3<Float>, yaw: Float, supportingObjectID: UUID?, room: PlacementGeometry, _ g: PlacementGuidance) -> String {
        if let free = freeLength({ frontBlocked(intake: intake, yaw: yaw, length: $0, supportingObjectID: supportingObjectID, room: room, g) }) {
            return "\(meters(Double(free))) m free in front of it."
        }
        return "More than \(meters(Double(measureReachMeters))) m free in front of it."
    }

    private static func measuredValues(intake: SIMD3<Float>, yaw: Float, supplies: [PlacementLabeledVent], supportingObjectID: UUID?, room: PlacementGeometry, _ g: PlacementGuidance) -> [String] {
        var lines = [freeInFrontSentence(intake: intake, yaw: yaw, supportingObjectID: supportingObjectID, room: room, g)]
        if let behind = freeLength({ backBlocked(intake: intake, yaw: yaw, length: $0, room: room, g) }) {
            lines.append("\(meters(Double(behind))) m from its back to the nearest wall.")
        } else {
            lines.append("More than \(meters(Double(measureReachMeters))) m from its back to the nearest wall.")
        }
        for supply in supplies {
            guard let off = angleOff(yaw, toward: supply.position, from: intake) else { continue }
            lines.append("\(supply.name) is \(Int((off / degree).rounded())) degrees off the front, \(meters(Double(simd_distance(supply.position, intake)))) m away.")
        }
        return lines
    }

    private static func meters(_ value: Double) -> String { PlacementGuidanceText.meters(value) }
}

/// Task 143 (store audit pass 12): whether the device, turned to a facing, sits fully on the top it stands on. The
/// candidate spots on a top were made for the device square with the top's sides (`PlacementCandidateGenerator`), and
/// the facing then turned it freely, so on a narrow top a turned device hung over the edge. Its footprint
/// (`SamplerDimensions`, width across its front, depth along it) is centered on the spot, as the suggestion stands it
/// (`PlacementGuidanceAdvisor.centered`), and must stay `PlacementSamplerFootprint.marginMeters` in from every edge.
struct PlacementFacingFit {
    private let top: PlacementLabeledObject
    private let halfWidth: Float
    private let halfDepth: Float
    private let margin = Float(PlacementSamplerFootprint.marginMeters)

    /// Nil off a top, or for a type whose size isn't known.
    init?(supportingObjectID: UUID?, samplerKind: String?, room: PlacementGeometry) {
        guard let supportingObjectID, let top = room.objects.first(where: { $0.object.id == supportingObjectID }),
              let entry = SamplerDimensions.entry(for: samplerKind), top.worldToLocal != nil else { return nil }
        self.top = top
        halfWidth = Float(entry.widthMeters) / 2
        halfDepth = Float(entry.depthMeters) / 2
    }

    /// The facings square with the top's sides: its own +Z, and a quarter, a half and three quarters of a turn on.
    var squareYaws: [Float] {
        let column = top.object.transform.simdMatrix.columns.2
        guard simd_length(SIMD2(column.x, column.z)) > 1e-4 else { return [] }
        let first = atan2(column.x, column.z)
        return (0..<4).map { PlacementFacing.normalized(first + Float($0) * .pi / 2) }
    }

    func fits(at center: SIMD3<Float>, yaw: Float) -> Bool {
        let front = SIMD2(sin(yaw), cos(yaw))
        let side = SIMD2(cos(yaw), -sin(yaw))
        let middle = SIMD2(center.x, center.z)
        for (a, b) in [(Float(1), Float(1)), (1, -1), (-1, 1), (-1, -1)] {
            let corner = middle + side * (a * halfWidth) + front * (b * halfDepth)
            guard let local = top.local(SIMD3(corner.x, top.center.y, corner.y)),
                  abs(local.x) <= top.halfSize.x - margin + 1e-4, abs(local.z) <= top.halfSize.z - margin + 1e-4 else { return false }
        }
        return true
    }
}
