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
}

/// The surface of the room model a kept candidate is in.
public enum HVACRoomSurfaceID: Hashable, Sendable {
    case floor, ceiling
    case wall(UUID)
}

/// Where a kept candidate is: its surface, and the normal it is scored with. Near the floor that
/// is the normal of the surface, not the measured one.
public struct HVACCandidatePlace: Equatable, Sendable {
    public var surface: HVACRoomSurfaceID
    public var normal: CodableVector3

    public init(surface: HVACRoomSurfaceID, normal: CodableVector3) {
        self.surface = surface
        self.normal = normal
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
/// 3. Within `floorNormalUntrustedHeightMeters` of the floor: on the floor, whatever the measured
///    normal says, or on the foot of a wall when it is at a wall and faces into the room from it.
///    It takes the normal of that surface.
/// 4. Within `roomSurfaceDistanceMeters` of the ceiling and facing down within
///    `roomSurfaceFacingDegrees`: in the ceiling.
/// 5. Within `roomSurfaceDistanceMeters` of a wall and facing into the room within
///    `roomSurfaceFacingDegrees`: in that wall.
/// 6. At a wall or the ceiling, facing another way: out. Anything else: out.
public struct HVACCandidateRoomRules: Sendable {
    private let floorY: Float
    private let ceilingY: Float
    private let walls: [RoomSurface]
    private let openings: [RoomSurface]
    private let furniture: [RoomObject]
    private static let facingCosine = cos(HVACDetectionConstants.roomSurfaceFacingDegrees * .pi / 180)

    public init?(geometry: RoomGeometry?) {
        guard let geometry else { return nil }
        let context = geometry.spatialContext
        let walls = geometry.surfaces.filter { $0.kind == .wall }
        guard !walls.isEmpty, let floorY = context.floorY, let ceilingY = context.ceilingY else { return nil }
        self.floorY = floorY
        self.ceilingY = ceilingY
        self.walls = walls
        openings = geometry.surfaces.filter { [.door, .window, .opening].contains($0.kind) }
        furniture = geometry.objects.filter { !HVACDetectionConstants.categoriesThatAreNotFurniture.contains($0.category) }
    }

    /// Section 2 of Task 36: smaller is out, with or without a room model.
    public static func isTooSmall(_ candidate: HVACCandidate) -> Bool {
        max(candidate.widthMeters, candidate.heightMeters) < HVACDetectionConstants.minimumLongerSideMeters
    }

    public func verdict(for candidate: HVACCandidate) -> HVACCandidateRoomVerdict {
        let center = candidate.center.simd
        let normal = candidate.normal.simd

        if openings.contains(where: { Self.liesOn($0, center) }) {
            return .setAside(.onWindowOrDoor)
        }
        if furniture.contains(where: { Self.distance(from: center, toBox: $0) <= HVACDetectionConstants.furnitureMarginMeters }) {
            return .setAside(.onFurniture)
        }

        let facingWall = nearestWall(to: center, facing: normal)
        if center.y - floorY <= HVACDetectionConstants.floorNormalUntrustedHeightMeters {
            if let facingWall {
                return .kept(HVACCandidatePlace(surface: .wall(facingWall.wall.id), normal: CodableVector3(facingWall.normal)))
            }
            return .kept(HVACCandidatePlace(surface: .floor, normal: CodableVector3(x: 0, y: 1, z: 0)))
        }

        let isAtCeiling = abs(ceilingY - center.y) <= HVACDetectionConstants.roomSurfaceDistanceMeters
        if isAtCeiling, simd_length(normal) > .ulpOfOne, -simd_normalize(normal).y >= Self.facingCosine {
            return .kept(HVACCandidatePlace(surface: .ceiling, normal: candidate.normal))
        }
        if let facingWall {
            return .kept(HVACCandidatePlace(surface: .wall(facingWall.wall.id), normal: candidate.normal))
        }
        let isAtAWall = walls.contains { Self.distance(from: center, toRectangle: $0).total <= HVACDetectionConstants.roomSurfaceDistanceMeters }
        return .setAside(isAtAWall || isAtCeiling ? .facesAwayFromItsSurface : .notOnARoomSurface)
    }

    /// The nearest wall within `roomSurfaceDistanceMeters` whose plane the normal faces within
    /// `roomSurfaceFacingDegrees`, with the wall's normal turned to the side the candidate was
    /// seen from. A candidate is only ever seen from the room side of a wall, so either side of
    /// the wall's own normal counts.
    private func nearestWall(to center: SIMD3<Float>, facing normal: SIMD3<Float>) -> (wall: RoomSurface, normal: SIMD3<Float>)? {
        guard simd_length(normal) > .ulpOfOne else { return nil }
        let unit = simd_normalize(normal)
        var best: (wall: RoomSurface, normal: SIMD3<Float>, distance: Float)?
        for wall in walls {
            let distance = Self.distance(from: center, toRectangle: wall).total
            guard distance <= HVACDetectionConstants.roomSurfaceDistanceMeters else { continue }
            let wallNormal = wall.worldNormal
            let cosine = simd_dot(unit, wallNormal)
            guard abs(cosine) >= Self.facingCosine else { continue }
            if best == nil || distance < best!.distance {
                best = (wall, cosine >= 0 ? wallNormal : -wallNormal, distance)
            }
        }
        return best.map { ($0.wall, $0.normal) }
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
