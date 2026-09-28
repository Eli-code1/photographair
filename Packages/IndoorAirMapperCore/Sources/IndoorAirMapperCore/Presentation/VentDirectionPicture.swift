import Foundation

/// The small drawing next to the direction control: the vent on its surface and arrows for the
/// way the air goes. Shapes only, no numbers.
public struct VentDirectionPicture: Equatable, Sendable {
    public enum Viewpoint: Equatable, Sendable {
        /// Seen from the side: a ceiling line at the top, the floor at the bottom, or the wall on the left.
        case ceilingFromSide, floorFromSide, wallFromSide
        /// Seen from the room, facing the wall.
        case wallFromFront
    }

    public var view: Viewpoint
    /// Arrow directions in the drawing: x to the right, y up. Empty when the direction is not known.
    public var arrows: [SIMD2<Float>]

    public static func make(for selection: VentDirectionSelection, surface: VentMountSurface) -> VentDirectionPicture {
        let fromSide: Viewpoint = surface == .ceiling ? .ceilingFromSide : (surface == .floor ? .floorFromSide : .wallFromSide)
        guard case .choice(let choice, _) = selection else { return VentDirectionPicture(view: fromSide, arrows: []) }
        let diagonal: Float = 0.7071
        switch choice {
        case .straightDown: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(0, -1)])
        case .toAllSides: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(-0.95, -0.3), SIMD2(0.95, -0.3), SIMD2(-0.5, -0.85), SIMD2(0.5, -0.85)])
        case .toTwoSides: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(-1, 0), SIMD2(1, 0)])
        case .toOneSide: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(1, 0)])
        case .straightOut: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(1, 0)])
        case .outAndDown: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(diagonal, -diagonal)])
        case .outAndUp: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(diagonal, diagonal)])
        case .alongWallLeft: return VentDirectionPicture(view: .wallFromFront, arrows: [SIMD2(-1, 0)])
        case .alongWallRight: return VentDirectionPicture(view: .wallFromFront, arrows: [SIMD2(1, 0)])
        case .straightUp: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(0, 1)])
        case .upAndToOneSide: return VentDirectionPicture(view: fromSide, arrows: [SIMD2(diagonal, diagonal)])
        case .notSure: return VentDirectionPicture(view: fromSide, arrows: [])
        }
    }
}
