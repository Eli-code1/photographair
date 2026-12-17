import Foundation
import simd

/// Task b115 (the owner's supply in a wooden box at the foot of a wall, its grille on the box's front face, which
/// slants back toward the wall: Review in 3D laid it flat on the floor). A vent low on a wall whose face slants out of
/// that wall: neither flat on the floor nor flat on the wall. The room rules keep such a candidate on the wall with
/// its measured facing when that facing is a plane fit through four corners (`HVACCandidate.isMeasuredAtItsCorners`,
/// b111's test), and `VentSurfaceSnap` lays a vent saved so on that wall's foot. Fix rounds 1 and 2: that facing is
/// `HVACCandidate.cornerFacing`, the mean of at least 3 four-corner sightings that agree, so a vent keeps its slant
/// though the detector also laid a box on its center hit, and a flat register whose corners caught the wall (each view
/// reading another lean) does not.
///
/// The rule (on the room rules' side), every number an existing one but fix round 1's minimum of 3 four-corner sightings:
/// - the center within `floorRegisterHeightMeters` of the floor and `floorRegisterWallDistanceMeters` of the wall (the
///   reach of task 65's floor register at the foot of a wall);
/// - the facing's level part points into the room from that wall, within `roomSurfaceFacingDegrees`;
/// - it leans up from level, and from straight up, by more than `meaningfulLeanDegrees` each, in whole degrees (b111's
///   "flat" limit): a slant, not a wall grille and not a floor register;
/// - when its size is known, the grille as measured (slanted, with its width and height) lies wholly in the room: no
///   corner behind the wall or under the floor. A face that slants out of a wall stands in front of it, while a grille
///   flush with the wall or lying on the floor that reads a lean would reach through it (the owner's low return behind
///   the owner's futon, 0.002 m off its wall and reading 19.5 degrees up, task 67).
public enum SlantedWallFootVent {
    /// The grille as measured: its pose (local X along the width, local Y along the height) and its sides.
    public struct Plate: Sendable {
        public var transform: SpatialTransform
        public var widthMeters: Float
        public var heightMeters: Float

        public init(transform: SpatialTransform, widthMeters: Float, heightMeters: Float) {
            self.transform = transform
            self.widthMeters = widthMeters
            self.heightMeters = heightMeters
        }

        /// Nil when a side is not known.
        public init?(transform: SpatialTransform, widthMeters: Double?, heightMeters: Double?) {
            guard let widthMeters, let heightMeters, widthMeters.isFinite, heightMeters.isFinite, widthMeters > 0, heightMeters > 0 else { return nil }
            self.init(transform: transform, widthMeters: Float(widthMeters), heightMeters: Float(heightMeters))
        }

        var corners: [SIMD3<Float>] {
            let matrix = transform.simdMatrix
            let signs: [SIMD2<Float>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
            return signs.map { sign in
                let corner = matrix * SIMD4<Float>(sign.x * widthMeters / 2, sign.y * heightMeters / 2, 0, 1)
                return SIMD3(corner.x, corner.y, corner.z)
            }
        }
    }

    public struct Wall: Equatable, Sendable {
        public var surface: RoomSurface
        /// Unit, level, into the room from the wall.
        public var normal: SIMD3<Float>
    }

    /// Up from level, in whole degrees, more than the flat limit from level and from straight up: neither a wall
    /// grille nor a floor register.
    public static func slants(_ normal: SIMD3<Float>) -> Bool {
        guard simd_length(normal) > .ulpOfOne else { return false }
        let fromLevel = Int((asin(max(-1, min(1, simd_normalize(normal).y))) * 180 / .pi).rounded())
        let limit = Int(VentSurfaceSnapConstants.meaningfulLeanDegrees)
        return fromLevel > limit && 90 - fromLevel > limit
    }

    /// The wall the vent slants out of, or nil when it slants out of none. Fix round 2: near a corner of the room, the
    /// wall it leans out of most squarely (its level facing nearest that wall's), the nearer one on a tie. `plate` nil: the size is not known,
    /// so only the place and the facing count.
    public static func wall(center: SIMD3<Float>, normal: SIMD3<Float>, plate: Plate? = nil, floorY: Float, walls: [RoomSurface]) -> Wall? {
        guard simd_length(normal) > .ulpOfOne, center.y - floorY <= HVACDetectionConstants.floorRegisterHeightMeters else { return nil }
        let unit = simd_normalize(normal)
        guard slants(unit) else { return nil }
        guard let level = VentDirectionFrame.unit(SIMD3(unit.x, 0, unit.z)) else { return nil }
        let facingCosine = cos(HVACDetectionConstants.roomSurfaceFacingDegrees * .pi / 180)
        var best: (wall: Wall, alignment: Float, distance: Float)?
        for surface in walls where surface.kind == .wall {
            let distance = distance(from: center, toRectangle: surface)
            guard distance <= HVACDetectionConstants.floorRegisterWallDistanceMeters,
                  let wallNormal = VentDirectionFrame.unit(SIMD3(surface.worldNormal.x, 0, surface.worldNormal.z)) else { continue }
            // A RoomPlan wall's normal may point either way; into the room is the side the vent is on. Fix round 2: so a
            // vent facing a wall in front of it (across a narrow alcove) does not lean out of that one.
            let side = simd_dot(center - surface.transform.position, wallNormal)
            let intoRoom = side >= 0 ? wallNormal : -wallNormal
            guard simd_dot(intoRoom, level) >= facingCosine else { continue }
            if let plate {
                let point = surface.transform.position
                guard plate.corners.allSatisfy({ simd_dot($0 - point, intoRoom) >= 0 && $0.y >= floorY }) else { continue }
            }
            let alignment = simd_dot(intoRoom, level)
            if let current = best, alignment < current.alignment - 1e-4 || (abs(alignment - current.alignment) <= 1e-4 && distance >= current.distance) {
                continue
            }
            best = (Wall(surface: surface, normal: intoRoom), alignment, distance)
        }
        return best?.wall
    }

    public static func wall(center: SIMD3<Float>, normal: SIMD3<Float>, plate: Plate? = nil, geometry: RoomGeometry) -> Wall? {
        guard let floorY = geometry.floorY else { return nil }
        return wall(center: center, normal: normal, plate: plate, floorY: floorY, walls: geometry.surfaces.filter { $0.kind == .wall })
    }

    /// The candidate as it would be saved facing `facing` (`HVACCandidate.confirmedTransform`): the grille as measured.
    /// Task 87: for a facing measured only by the depth inside the vent model's boxes, the part of the box that was
    /// measured, its middle (`HVACDetectorBoxDepth.innerShare` of each side). The box is a loose box around the vent,
    /// so a face that fills the corner of the wall and the floor would reach through both; its middle, which the depth
    /// showed on one plane, lies in the room.
    static func plate(of candidate: HVACCandidate, facing: CodableVector3) -> Plate? {
        var facingSo = candidate
        facingSo.normal = facing
        guard let transform = try? facingSo.confirmedTransform() else { return nil }
        let share = candidate.facingIsMeasuredOnlyByDepth ? HVACDetectorBoxDepth.innerShare : 1
        return Plate(transform: transform, widthMeters: Double(candidate.widthMeters * share), heightMeters: Double(candidate.heightMeters * share))
    }

    /// From the point to the wall's rectangle (as the room rules measure it).
    private static func distance(from point: SIMD3<Float>, toRectangle surface: RoomSurface) -> Float {
        let local = surface.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
        let outsideX = max(abs(local.x) - surface.dimensions.x / 2, 0)
        let outsideY = max(abs(local.y) - surface.dimensions.y / 2, 0)
        return (outsideX * outsideX + outsideY * outsideY + local.z * local.z).squareRoot()
    }
}
