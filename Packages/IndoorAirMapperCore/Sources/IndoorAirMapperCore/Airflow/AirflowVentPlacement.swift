import Foundation
import simd

/// Where the estimate takes each vent to be, and what it tells the reader about vents it could not draw.
enum AirflowVentPlacement {
    /// The input with every vent that sits just behind a surface moved onto it, and the IDs of those moved.
    /// Only the estimate sees the moved position; the stored annotation is never changed. Task b85: vents are
    /// moved into the room when they are saved (`VentIntoRoom`), so this is a safety net that should find
    /// nothing to do; what it still moves is recorded as "estimate fallback" (`fallbackMoves`).
    static func placed(_ input: AirflowInput) -> (input: AirflowInput, moved: [UUID]) {
        let moves = fallbackMoves(input)
        guard !moves.isEmpty else { return (input, []) }
        var placed = input
        placed.hvac = input.hvac.map { vent in moves.first { $0.vent.id == vent.id }?.vent ?? vent }
        return (placed, moves.map(\.vent.id))
    }

    /// Task b85: every vent the estimate's own snap would move, with the facts for the record. The surface is
    /// the vent's own (by the way it faces), the surface distance is the length of the snap, and `outside` says
    /// which way the saved place is outside the room model (empty when it is inside but faces into a surface
    /// close in front of it).
    public static func fallbackMoves(_ input: AirflowInput) -> [VentIntoRoomMove] {
        guard let space = input.geometry.flatMap(AirflowSpace.init)?.withoutObstacles else { return [] }
        let model = VentRoomModel(geometry: input.geometry)
        return input.hvac.compactMap { vent in
            guard let position = snappedPosition(of: vent, in: space),
                  let transform = try? vent.transform.settingPosition(position)
            else { return nil }
            var copy = vent
            copy.transform = transform
            let from = vent.transform.position
            return VentIntoRoomMove(
                vent: copy, from: from, to: position, surface: VentDirectionFrame(vent: vent).surface,
                outside: model?.outsideSides(of: from) ?? [], surfaceDistanceMeters: simd_distance(from, position), turned: false
            )
        }
    }

    /// A vent whose into-room direction meets a wall or the floor within `ventSnapDistanceMeters` is behind that
    /// surface in the simplified room model: the result is the point just in front of it. Furniture is not a
    /// surface here, so a register under a table is never lifted onto the table. Crossings within the mounting
    /// tolerance are the vent's own surface, which is where it already is.
    private static func snappedPosition(of vent: HVACAnnotation, in space: AirflowSpace) -> SIMD3<Float>? {
        let position = vent.transform.position
        guard SpatialMath.isFinite(position) else { return nil }
        let intoRoom = AirflowVents.intoRoomDirection(for: vent)
        let reach = position + intoRoom * AirflowConstants.ventSnapDistanceMeters
        guard case .blocked(let stop, let normal) = space.trace(from: position, to: reach, ignoringFirstMeters: AirflowConstants.mountingSurfaceToleranceMeters) else { return nil }
        // The stop lies the wall standoff in front of the surface on the vent's side, measured along the surface
        // normal. Going on past the surface by the vent standoff puts the vent just in front of it, in the room.
        let approach = max(abs(simd_dot(intoRoom, normal)), AirflowConstants.minimumApproachCosine)
        let along = simd_distance(position, stop) + (AirflowConstants.wallStandoffMeters + AirflowConstants.snappedVentStandoffMeters) / approach
        let snapped = position + intoRoom * along
        guard space.bounds.contains(snapped, tolerance: AirflowConstants.boundsToleranceMeters) else { return nil }
        return snapped
    }

    /// A plain reason for every vent the picture treats specially: a supply that got no pathway at all, one whose every pathway stays under the furniture over it, or one with an outlet close by. Made from the pathways traced,
    /// before any is left out for readability. Nil when there is nothing to say. Nothing is said about missing
    /// pathways when the person turned pathways off.
    /// Task b85: nothing is said about a vent the estimate moved, or one outside the room model: the vent is
    /// moved into the room when it is saved, and the screens never say how it got there.
    static func notes(input: AirflowInput, traced: [AirflowStreamline]) -> [AirflowVentNote]? {
        let space = input.geometry.flatMap(AirflowSpace.init)
        let withPathways = Set(traced.map(\.sourceHVACID))
        var notes: [AirflowVentNote] = []
        for vent in input.hvac {
            if let space, isInsideFurniture(vent, space: space) {
                notes.append(AirflowVentNote(hvacID: vent.id, kind: .insideFurniture))
            }
            guard input.includeStreamlines, vent.type == .supply else { continue }
            if hasOutletClose(to: vent, in: input.hvac) {
                notes.append(AirflowVentNote(hvacID: vent.id, kind: .shortWayToOutlet))
            }
            if withPathways.contains(vent.id) {
                if let space, isKeptUnderFurniture(vent, traced: traced, space: space) {
                    notes.append(AirflowVentNote(hvacID: vent.id, kind: .coveredByFurniture))
                }
                continue
            }
            notes.append(AirflowVentNote(hvacID: vent.id, kind: space == nil ? .noRoomModel : .noPathwayBlocked))
        }
        return notes.isEmpty ? nil : notes
    }

    /// True when a return or exhaust lies within `shortWayDistanceMeters` of the supply, the straight distance
    /// with the height in it. Task 68: measured along the floor before, so a return 2.15 m above a floor register
    /// 1.4 m away counted as close (review C, "Mom").
    static func hasOutletClose(to vent: HVACAnnotation, in hvac: [HVACAnnotation]) -> Bool {
        let position = vent.transform.position
        return hvac.filter(AirflowVents.isSink).contains { outlet in
            simd_distance(outlet.transform.position, position) <= AirflowConstants.shortWayDistanceMeters
        }
    }

    /// True when furniture lies over the vent and every pathway traced from it ends still under that furniture,
    /// so what is drawn stops out of sight and would otherwise say nothing.
    private static func isKeptUnderFurniture(_ vent: HVACAnnotation, traced: [AirflowStreamline], space: AirflowSpace) -> Bool {
        let covering = space.obstacles(covering: vent.transform.position)
        guard !covering.isEmpty else { return false }
        return traced.filter { $0.sourceHVACID == vent.id }.allSatisfy { line in
            guard let last = line.points.last?.simd else { return true }
            return !space.obstacles(covering: last).isDisjoint(with: covering)
        }
    }

    /// The same test the pathway tracing uses to set furniture aside for a vent's own air.
    static func isInsideFurniture(_ vent: HVACAnnotation, space: AirflowSpace) -> Bool {
        !space.obstacles(containingAnyOf: [vent.transform.position], tolerance: AirflowConstants.ventInsideObjectToleranceMeters).isEmpty
    }
}
