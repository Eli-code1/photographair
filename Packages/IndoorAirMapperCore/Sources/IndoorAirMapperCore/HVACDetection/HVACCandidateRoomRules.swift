import Foundation
import simd

/// Why a candidate that was seen is not offered (Task 36). Kept with the candidate in
/// hvac-candidates.json, so a vent added by hand can still find what the app saw there.
public enum HVACCandidateSetAsideReason: String, Codable, Sendable, CaseIterable {
    /// The longer side is under `minimumLongerSideMeters` (an outlet, a knob).
    case tooSmall
    /// Task 40: the longer side is over `maximumPlausibleSideMeters` (a baseboard, the edge of a board).
    case tooLarge
    /// On a window, a door, or an opening of the room model (blinds, a door knob).
    case onWindowOrDoor
    /// Inside the box of a piece of furniture of the room model, or right at one of its faces.
    case onFurniture
    /// Not at a wall, the floor, or the ceiling of the room model (a box on a table, a lamp).
    case notOnARoomSurface
    /// At a wall or the ceiling, but not facing into the room from it (a shelf, a table top).
    case facesAwayFromItsSurface
    /// Another candidate of the same thing, seen more often, is offered instead.
    case sameAsAnother
    /// Task 40: a part of another candidate, which is offered with the size of their union.
    case partOfAnother
    /// Seen, but never often and steadily enough to be offered (Task 33b).
    case notSeenEnough
    /// Task 41: a tile of the ceiling with a smaller candidate inside it, which is offered instead.
    case ceilingTileAroundAnother
    /// Task 65: within `HVACConfirmedVentJoin.radiusMeters` of a vent that was confirmed or placed:
    /// the same vent seen again (`HVACConfirmedVentJoin`).
    case joinedWithConfirmedVent
}

/// The surface of the room model a kept candidate is in.
public enum HVACRoomSurfaceID: Hashable, Sendable {
    case floor, ceiling
    case wall(UUID)
}

/// Where a kept candidate is: its surface, and the normal it is scored with. Near the floor that
/// is the normal of the surface, not the measured one, except for a slanted face measured at its corners (task b115).
public struct HVACCandidatePlace: Equatable, Sendable {
    public var surface: HVACRoomSurfaceID
    public var normal: CodableVector3
    /// Task 67: kept on its wall although a furniture box reaches it (a wall vent behind a sofa).
    public var isBehindFurniture: Bool

    public init(surface: HVACRoomSurfaceID, normal: CodableVector3, isBehindFurniture: Bool = false) {
        self.surface = surface
        self.normal = normal
        self.isBehindFurniture = isBehindFurniture
    }
}

public enum HVACCandidateRoomVerdict: Equatable, Sendable {
    case kept(HVACCandidatePlace)
    case setAside(HVACCandidateSetAsideReason)
}

/// Task 36: a vent is in a wall, in the floor, or in the ceiling of the room model. Nil for a room
/// without a room model (no walls), which keeps the behavior from before.
///
/// The rules, in the order they are checked:
/// 1. On a window, a door, or an opening: out.
/// 2. Inside the box of a piece of furniture, or within `furnitureMarginMeters` of its faces: out.
///    Stairs are not furniture: a vent can be in the wall beside them.
/// 3b. Task b115: a face low on a wall that slants out of it (`SlantedWallFootVent`), its facing a plane fit through
///    four corners (`HVACCandidate.cornerFacing`: the four-corner sightings' own facing when there are at least 3 and
///    they agree, center hits ignored; fix rounds 1 and 2): on that wall, with that facing. A center hit near the floor is not trusted, so
///    it goes on to the rules below as before.
/// 3a. Task 65: normal pointing up, within `floorRegisterHeightMeters` of the floor and
///    `floorRegisterWallDistanceMeters` of a wall: a floor register at the wall's foot, on the floor.
///    Task 67: not a candidate on a wall (its normal within `behindFurnitureMaximumDegreesFromLevel`
///    of level) whose center is within `behindFurnitureWallDistanceMeters` of a wall: a wall vent
///    behind a sofa whose box reaches the wall. It goes on to the rules below, marked
///    `isBehindFurniture`.
/// 3. Within `floorNormalUntrustedHeightMeters` of the floor: on the floor, whatever the measured
///    normal says, or on the foot of a wall when it is at a wall and faces into the room from it.
///    It takes the normal of that surface.
/// 4. Within `roomSurfaceDistanceMeters` of the ceiling and facing down within
///    `roomSurfaceFacingDegrees`: in the ceiling.
/// 5. Within `roomSurfaceDistanceMeters` of a wall and facing into the room within
///    `roomSurfaceFacingDegrees`: in that wall.
/// 6. At a wall or the ceiling, facing another way: out. Anything else: out.
///
/// Task 142 (audit VENT-4, VENT-5, VENT-6): "the floor" and "the ceiling" above are the floor under and the ceiling over
/// the candidate (`VentRoomHeights`): RoomPlan's floors, the level parts the mesh measured (`RoomLevelParts`) and, where
/// the mesh measured no ceiling, the top of the wall right beside it, so a diffuser in a lowered part of a ceiling and a
/// register on a raised part of a floor are kept. Fix round 1: rules 1 and 2 use RoomPlan's floor only. A floor or ceiling candidate beyond the room's walls (seen through a door, a window or an opening) is not
/// this room's: with a closed outline of walls when it is clearly outside it and more than `roomSurfaceDistanceMeters`
/// from every wall, with an open one when it lies beyond the plane of a door, a window or an opening by more than that,
/// within its width.
public struct HVACCandidateRoomRules: Sendable {
    private let floorY: Float
    private let ceilingY: Float
    private let heights: VentRoomHeights
    private let walls: [RoomSurface]
    private let openings: [RoomSurface]
    private let furniture: [RoomObject]
    /// Audit VENT-4: the walls seen from above, to tell a floor or ceiling vent inside them from one seen through a
    /// door (only when they close into one outline, as task b85 judges vents outside the room).
    private let plan: VentWallPlan
    private static let facingCosine = cos(HVACDetectionConstants.roomSurfaceFacingDegrees * .pi / 180)

    /// `levels`: the level parts of the floor and the ceiling the mesh measured, in the numbers of `geometry` (task 142).
    public init?(geometry: RoomGeometry?, levels: RoomLevelParts? = nil) {
        guard let geometry else { return nil }
        let context = geometry.spatialContext
        let walls = geometry.surfaces.filter { $0.kind == .wall }
        guard !walls.isEmpty, let floorY = context.floorY, let ceilingY = context.ceilingY else { return nil }
        self.floorY = floorY
        self.ceilingY = ceilingY
        self.walls = walls
        openings = geometry.surfaces.filter { [.door, .window, .opening].contains($0.kind) }
        furniture = geometry.objects.filter { !HVACDetectionConstants.categoriesThatAreNotFurniture.contains($0.category) }
        plan = VentWallPlan(walls: walls)
        heights = VentRoomHeights(lowestFloorY: floorY, highestCeilingY: ceilingY, floors: geometry.surfaces.filter { $0.kind == .floor },
                                  furniture: furniture, plan: plan, parts: levels)
        roomSide = Self.roomSide(of: walls)
        outline = AirflowWallOutline(walls: walls)
    }

    /// Task 142: the middle of the walls' feet, each weighted by its length: the room's side of a door in an outline
    /// that doesn't close.
    private let roomSide: SIMD2<Float>?

    private static func roomSide(of walls: [RoomSurface]) -> SIMD2<Float>? {
        var sum = SIMD2<Float>(0, 0)
        var total: Float = 0
        for wall in walls {
            let foot = wall.worldCorners.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
            guard foot.count == 2, foot.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { continue }
            let length = simd_distance(foot[0], foot[1])
            sum += length * (foot[0] + foot[1]) / 2
            total += length
        }
        return total > .ulpOfOne ? sum / total : nil
    }

    /// Audit VENT-4: clearly outside a closed outline of walls, seen from above. Task 142: and more than
    /// `roomSurfaceDistanceMeters` from every wall, so a vent at a wall's foot measured a little behind it stays; with an
    /// outline that doesn't close, beyond a door, a window or an opening (`isBeyondAnOpening`).
    private func isOutsideTheWalls(_ center: SIMD3<Float>) -> Bool {
        let flat = SIMD2(center.x, center.z)
        guard plan.segments.count >= 3, plan.distance(flat) > HVACDetectionConstants.roomSurfaceDistanceMeters else { return false }
        if plan.isClosed { return plan.isClearlyOutside(flat) }
        return outline.isOpenlyOutside(center) && isBeyondAnOpening(center)
    }

    /// Task 142: the walls seen from above, to tell a spot the walls don't surround (`AirflowWallOutline.isOpenlyOutside`:
    /// half the rays from it meet no wall) in an outline that doesn't close.
    private let outline: AirflowWallOutline

    /// Task 142: with an outline of walls that doesn't close, the count of crossings can't tell inside from outside (a
    /// partition makes it even inside a scan of several spaces, as the frozen test rooms showed; a measurement, nothing
    /// tuned), but a spot the walls don't surround, within the width of a door, a window or an opening seen straight on,
    /// and beyond its plane on the side away from the room by more than `roomSurfaceDistanceMeters`, is seen through it.
    private func isBeyondAnOpening(_ center: SIMD3<Float>) -> Bool {
        guard let roomSide else { return false }
        let margin = HVACDetectionConstants.roomSurfaceDistanceMeters
        return openings.contains { opening in
            let inverse = opening.transform.simdMatrix.inverse
            let local = inverse * SIMD4<Float>(center, 1)
            guard abs(local.x) <= opening.dimensions.x / 2 else { return false }
            let side = (inverse * SIMD4<Float>(roomSide.x, opening.transform.position.y, roomSide.y, 1)).z
            guard abs(side) > margin else { return false }
            return local.z * (side > 0 ? 1 : -1) < -margin
        }
    }

    /// Task 142: the floor under the candidate and its own half size.
    private func floorUnder(_ candidate: HVACCandidate, facing normal: SIMD3<Float>) -> Float {
        let facesUp = simd_length(normal) > .ulpOfOne && simd_normalize(normal).y >= HVACDetectionConstants.floorRegisterMinimumUpwardNormal
        return heights.floorY(under: candidate.center.simd, radius: Self.radius(of: candidate), facesUp: facesUp)
    }

    private static func radius(of candidate: HVACCandidate) -> Float {
        let side = max(candidate.widthMeters, candidate.heightMeters)
        return side.isFinite ? max(side, 0) / 2 : 0
    }

    private static func facesDown(_ normal: SIMD3<Float>) -> Bool {
        simd_length(normal) > .ulpOfOne && -simd_normalize(normal).y >= facingCosine
    }

    /// Task 142: the floor under and the ceiling over the candidate, for the scorer's place points: the ceiling it is at
    /// when it is at one, else the highest wall top, as before. With no parts and one floor, the room's own heights.
    public func spatialContext(for candidate: HVACCandidate) -> RoomSpatialContext {
        let normal = candidate.normal.simd
        let floor = floorUnder(candidate, facing: normal)
        let ceiling = heights.ceilingY(at: candidate.center.simd, radius: Self.radius(of: candidate), facesDown: Self.facesDown(normal), floorY: floor)
        return RoomSpatialContext(floorY: floor, ceilingY: ceiling ?? ceilingY)
    }

    /// Task 142, fix round 2 (review 2, M-c): whether the rules were made with the mesh's floor or ceiling parts.
    public var hasLevelParts: Bool { heights.hasParts }

    /// Task 142, fix round 1 (review 1, M1): the heights to score `candidate` with and to record with its answer: its
    /// own floor and ceiling where they aren't the room's (a lowered part of the ceiling, a raised part of the floor),
    /// `otherwise` where they are, so a room of one floor and one ceiling height scores exactly as before.
    public func scoringContext(for candidate: HVACCandidate, otherwise: RoomSpatialContext) -> RoomSpatialContext {
        let local = spatialContext(for: candidate)
        return local == RoomSpatialContext(floorY: floorY, ceilingY: ceilingY) ? otherwise : local
    }

    /// Section 2 of Task 36: smaller is out, with or without a room model.
    public static func isTooSmall(_ candidate: HVACCandidate) -> Bool {
        max(candidate.widthMeters, candidate.heightMeters) < HVACDetectionConstants.minimumLongerSideMeters
    }

    public func verdict(for candidate: HVACCandidate) -> HVACCandidateRoomVerdict {
        let measured = verdict(for: candidate, facing: candidate.normal)
        // Task b115, fix round 1: a wall or ceiling vent keeps its four-corner sightings' own facing, so the tilt b111
        // takes from the saved facing is theirs and the drawn plate matches it. Fix round 2 (review finding 3): only when
        // the rules on that facing keep it on the same surface as its own measured facing (within 35 degrees of it, and
        // not taken by another rule). So the list, rebuilt from its kept candidates, gives the same place again; a facing
        // past that keeps today's (the mean of every sighting).
        guard case .kept(var place) = measured, let corner = candidate.cornerFacing,
              Self.isSame(place.normal, candidate.normal), !Self.isSame(corner, candidate.normal),
              case .kept(let onCorner) = verdict(for: candidate, facing: corner),
              onCorner.surface == place.surface, Self.isSame(onCorner.normal, corner) else { return measured }
        place.normal = corner
        return .kept(place)
    }

    private static func isSame(_ a: CodableVector3, _ b: CodableVector3) -> Bool {
        simd_distance(a.simd, b.simd) <= 1e-5
    }

    /// The rules for the candidate as if it faced `facing` (its measured normal, or its four-corner facing).
    private func verdict(for candidate: HVACCandidate, facing: CodableVector3) -> HVACCandidateRoomVerdict {
        let center = candidate.center.simd
        let normal = facing.simd
        // Task 142, fix round 1 (review 1, C2): the floor RoomPlan shows under this candidate decides the door band and the
        // furniture rule, as before; a floor part the mesh measured decides only once the candidate is clear of furniture.
        let roomPlanFloorY = heights.roomPlanFloorY(under: center)

        // Audit VENT-12: a door, an opening and a floor length window end at the floor, where a floor register's center
        // is within a centimeter. The lowest `floorNormalUntrustedHeightMeters` of an opening is left to the floor rules,
        // so the same register isn't kept or dropped by a millimeter between scans.
        let isAtFloorHeight = center.y - roomPlanFloorY <= HVACDetectionConstants.floorNormalUntrustedHeightMeters
        if !isAtFloorHeight, openings.contains(where: { Self.liesOn($0, center) }) {
            return .setAside(.onWindowOrDoor)
        }
        // Audit VENT-13: RoomPlan's box of a table, bed or desk reaches the floor, so a floor register under it with a
        // grille, or one the vent model saw, is not taken for the furniture. Only away from the walls: at a wall, task
        // 67's rules decide (the return behind the futon, whose vent model boxes read up, stays a wall vent).
        let looksLikeAVent = HVACCandidateSelection.hasGrilleStructure(candidate)
            || candidate.seenByDetector >= HVACLikelyCandidateConstants.minimumModelSightingsForOutline
        let isAwayFromTheWalls = !walls.contains {
            Self.distance(from: center, toRectangle: $0).total <= HVACDetectionConstants.behindFurnitureWallDistanceMeters
        }
        let isInFurniture = !(isAtFloorHeight && looksLikeAVent && isAwayFromTheWalls)
            && furniture.contains { Self.distance(from: center, toBox: $0) <= HVACDetectionConstants.furnitureMarginMeters }
        // Task 67: a wall vent behind a sofa stays, although the sofa's box reaches the wall.
        let isBehindFurniture = isInFurniture && isOnAWallBehindFurniture(center, normal: normal)
        if isInFurniture, !isBehindFurniture {
            return .setAside(.onFurniture)
        }
        // Task 142: the floor under this candidate, a platform or step the mesh measured included.
        let floorY = floorUnder(candidate, facing: normal)

        // Task b115: a face low on a wall that slants out of it, measured at its corners, keeps its slant on that wall.
        // Fix round 1: measured by its four-corner sightings, center hits ignored. Fix round 2: only when they agree
        // (`cornerFacing`); a file without that, as written before, never gets here.
        if let corner = candidate.cornerFacing,
           let slanted = SlantedWallFootVent.wall(center: center, normal: corner.simd, plate: SlantedWallFootVent.plate(of: candidate, facing: corner), floorY: floorY, walls: walls) {
            return .kept(HVACCandidatePlace(surface: .wall(slanted.surface.id), normal: corner, isBehindFurniture: isBehindFurniture))
        }
        // Task 65: a floor register at the foot of a wall keeps the floor's direction.
        if isFloorRegisterAtAWallFoot(center: center, normal: normal, floorY: floorY), !isOutsideTheWalls(center) {
            return .kept(HVACCandidatePlace(surface: .floor, normal: CodableVector3(x: 0, y: 1, z: 0)))
        }
        let facingWall = nearestWall(to: center, facing: normal)
        // Bug hunt 1 (the controller's ruling): a facing measured as a plane (four corners, or the depth inside the
        // vent model's boxes, task 87) that faces a wall decides near the floor: a vent low in that wall, out to the 15
        // cm at which saving lays it on the wall (review 2, L1), and up to task 65's wall foot height
        // (`floorRegisterHeightMeters`), since the face of a baseboard register stands out from its wall. A center hit keeps the rules below: it
        // can't tell a low wall vent from a floor register (review C's floor register read 9.4 cm up).
        if facingWall == nil, candidate.trustedFacing != nil, center.y - floorY <= HVACDetectionConstants.floorRegisterHeightMeters,
           // Review 2, L1: out to the 15 cm at which saving lays a vent on its wall (`VentSurfaceSnap`), never floating.
           let footWall = nearestWall(to: center, facing: normal, within: VentSurfaceSnapConstants.maximumDistanceMeters) {
            return .kept(HVACCandidatePlace(surface: .wall(footWall.wall.id), normal: CodableVector3(footWall.normal), isBehindFurniture: isBehindFurniture))
        }
        if center.y - floorY <= HVACDetectionConstants.floorNormalUntrustedHeightMeters {
            if let facingWall {
                return .kept(HVACCandidatePlace(surface: .wall(facingWall.wall.id), normal: CodableVector3(facingWall.normal), isBehindFurniture: isBehindFurniture))
            }
            if isOutsideTheWalls(center) { return .setAside(.notOnARoomSurface) }
            return .kept(HVACCandidatePlace(surface: .floor, normal: CodableVector3(x: 0, y: 1, z: 0), isBehindFurniture: isBehindFurniture))
        }

        // Task 142: any ceiling the scan shows over it: a lowered part, a vault, or the room's highest wall top.
        let isAtCeiling = heights.ceilingY(at: center, radius: Self.radius(of: candidate), facesDown: Self.facesDown(normal), floorY: floorY) != nil
        if isAtCeiling, Self.facesDown(normal) {
            if isOutsideTheWalls(center) { return .setAside(.notOnARoomSurface) }
            return .kept(HVACCandidatePlace(surface: .ceiling, normal: facing, isBehindFurniture: isBehindFurniture))
        }
        if let facingWall {
            return .kept(HVACCandidatePlace(surface: .wall(facingWall.wall.id), normal: facing, isBehindFurniture: isBehindFurniture))
        }
        let isAtAWall = walls.contains { Self.distance(from: center, toRectangle: $0).total <= HVACDetectionConstants.roomSurfaceDistanceMeters }
        return .setAside(isAtAWall || isAtCeiling ? .facesAwayFromItsSurface : .notOnARoomSurface)
    }

    /// Task 65: the normal points up (`floorRegisterMinimumUpwardNormal`), the center is within
    /// `floorRegisterHeightMeters` of the floor and `floorRegisterWallDistanceMeters` of a wall.
    private func isFloorRegisterAtAWallFoot(center: SIMD3<Float>, normal: SIMD3<Float>, floorY: Float) -> Bool {
        guard simd_length(normal) > .ulpOfOne,
              simd_normalize(normal).y >= HVACDetectionConstants.floorRegisterMinimumUpwardNormal,
              center.y - floorY <= HVACDetectionConstants.floorRegisterHeightMeters else { return false }
        return walls.contains { Self.distance(from: center, toRectangle: $0).total <= HVACDetectionConstants.floorRegisterWallDistanceMeters }
    }

    /// Task 67: on a wall (the normal within `behindFurnitureMaximumDegreesFromLevel` of level) and
    /// with its center within `behindFurnitureWallDistanceMeters` of a wall of the room model.
    private func isOnAWallBehindFurniture(_ center: SIMD3<Float>, normal: SIMD3<Float>) -> Bool {
        guard simd_length(normal) > .ulpOfOne else { return false }
        let limit = sin(HVACDetectionConstants.behindFurnitureMaximumDegreesFromLevel * .pi / 180)
        guard abs(simd_normalize(normal).y) <= limit else { return false }
        return walls.contains { Self.distance(from: center, toRectangle: $0).total <= HVACDetectionConstants.behindFurnitureWallDistanceMeters }
    }

    /// Task 57: whether the room model, seen along this ray, shows a window, a door, or an opening
    /// first. The ray meets the room where it first meets a wall, the floor, or the ceiling;
    /// an opening counts when the ray meets it no more than `roomSurfaceDistanceMeters` beyond
    /// that, since an opening lies in its wall. Furniture is not looked at: what stands in front
    /// of a window is not a vent in the window's wall either.
    public func isOnAnOpening(alongRayFrom origin: SIMD3<Float>, direction: SIMD3<Float>) -> Bool {
        guard simd_length(direction) > .ulpOfOne, !openings.isEmpty else { return false }
        let unit = simd_normalize(direction)
        let nearestOpening = openings.compactMap { Self.hitDistance(of: $0, from: origin, along: unit) }.min()
        guard let nearestOpening else { return false }
        var nearestRoom = walls.compactMap { Self.hitDistance(of: $0, from: origin, along: unit) }.min() ?? .infinity
        for planeY in [floorY, ceilingY] where abs(unit.y) > .ulpOfOne {
            let distance = (planeY - origin.y) / unit.y
            if distance > 0 { nearestRoom = min(nearestRoom, distance) }
        }
        return nearestOpening <= nearestRoom + HVACDetectionConstants.roomSurfaceDistanceMeters
    }

    /// How far along the ray it meets the rectangle of the surface, nil when it passes by or the
    /// rectangle is behind.
    private static func hitDistance(of surface: RoomSurface, from origin: SIMD3<Float>, along unit: SIMD3<Float>) -> Float? {
        let inverse = surface.transform.simdMatrix.inverse
        let localOrigin = inverse * SIMD4<Float>(origin, 1)
        let localDirection = inverse * SIMD4<Float>(unit, 0)
        guard abs(localDirection.z) > .ulpOfOne else { return nil }
        let distance = -localOrigin.z / localDirection.z
        guard distance > 0, distance.isFinite else { return nil }
        let hit = localOrigin + distance * localDirection
        guard abs(hit.x) <= surface.dimensions.x / 2, abs(hit.y) <= surface.dimensions.y / 2 else { return nil }
        // The surface's transform has no scale, so the local distance is the distance in the room.
        return distance
    }

    /// The nearest wall within `roomSurfaceDistanceMeters` whose plane the normal faces within
    /// `roomSurfaceFacingDegrees`, with the wall's normal turned to the side the candidate was
    /// seen from. A candidate is only ever seen from the room side of a wall, so either side of
    /// the wall's own normal counts.
    private func nearestWall(to center: SIMD3<Float>, facing normal: SIMD3<Float>, within reach: Float = HVACDetectionConstants.roomSurfaceDistanceMeters) -> (wall: RoomSurface, normal: SIMD3<Float>)? {
        guard simd_length(normal) > .ulpOfOne else { return nil }
        let unit = simd_normalize(normal)
        var best: (wall: RoomSurface, normal: SIMD3<Float>, distance: Float)?
        for wall in walls {
            let distance = Self.distance(from: center, toRectangle: wall).total
            guard distance <= reach else { continue }
            let wallNormal = wall.worldNormal
            let cosine = simd_dot(unit, wallNormal)
            guard abs(cosine) >= Self.facingCosine else { continue }
            if best == nil || distance < best!.distance {
                best = (wall, cosine >= 0 ? wallNormal : -wallNormal, distance)
            }
        }
        return best.map { ($0.wall, $0.normal) }
    }

    /// Review of task 115, S4: the point lies on a window, a door or an opening of `surfaces` (RoomPlan's live room during
    /// a first scan, when there is no room model yet), by the rule the room model's own openings use.
    public static func liesOnAnOpening(_ point: SIMD3<Float>, of surfaces: [RoomSurface]) -> Bool {
        surfaces.contains { [.door, .window, .opening].contains($0.kind) && liesOn($0, point) }
    }

    /// Inside the rectangle seen straight on, and within `roomSurfaceDistanceMeters` of its plane.
    private static func liesOn(_ surface: RoomSurface, _ point: SIMD3<Float>) -> Bool {
        let distance = distance(from: point, toRectangle: surface)
        return distance.inPlane == 0 && distance.offPlane <= HVACDetectionConstants.roomSurfaceDistanceMeters
    }

    private static func distance(from point: SIMD3<Float>, toRectangle surface: RoomSurface) -> (total: Float, inPlane: Float, offPlane: Float) {
        let local = surface.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
        let outsideX = max(abs(local.x) - surface.dimensions.x / 2, 0)
        let outsideY = max(abs(local.y) - surface.dimensions.y / 2, 0)
        let inPlane = (outsideX * outsideX + outsideY * outsideY).squareRoot()
        let offPlane = abs(local.z)
        return ((inPlane * inPlane + offPlane * offPlane).squareRoot(), inPlane, offPlane)
    }

    /// Zero inside the box.
    private static func distance(from point: SIMD3<Float>, toBox object: RoomObject) -> Float {
        let local = object.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
        let half = object.dimensions.simd / 2
        let outside = SIMD3<Float>(max(abs(local.x) - half.x, 0), max(abs(local.y) - half.y, 0), max(abs(local.z) - half.z, 0))
        return simd_length(outside)
    }
}
