import Foundation
import simd

// The models of the app (samplers, doors, windows) are lists of simple parts. This turns such a
// part into a node of the 3D file, so the file shows the same model as the 3D review.
extension AnnotatedRoomSceneBuilder {
    /// "#RRGGBB" as red, green, blue from 0 to 1. Mid gray for anything else, so a color that
    /// cannot be read never stops a file from being written.
    static func color(hex: String) -> SIMD3<Float> {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return SIMD3(repeating: 0.5) }
        return SIMD3(Float((value >> 16) & 0xFF), Float((value >> 8) & 0xFF), Float(value & 0xFF)) / 255
    }

    /// One material per color and opacity, named after both, so equal looks share a material.
    static func material(prefix: String, hex: String, opacity: Float) -> USDMaterial {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let percent = Int((min(max(opacity, 0), 1) * 100).rounded())
        return USDMaterial(name: "\(prefix)_\(digits.uppercased())_\(percent)", color: color(hex: hex), opacity: opacity)
    }

    /// The pose of a part: turned about `axis` by `radians`, then moved to `position`.
    static func pose(at position: SIMD3<Float>, axis: SIMD3<Float>, radians: Float) -> simd_float4x4 {
        var matrix = matrix_identity_float4x4
        if radians != 0, radians.isFinite, SpatialMath.isFinite(axis), simd_length(axis) > Drawing.smallestSize {
            matrix = simd_float4x4(simd_quatf(angle: radians, axis: simd_normalize(axis)))
        }
        matrix.columns.3 = SIMD4<Float>(SpatialMath.isFinite(position) ? position : .zero, 1)
        return matrix
    }

    /// A part of a door, a window, or a piece of furniture.
    static func node(for part: FurniturePart) -> USDNode? {
        let shape: USDShape
        switch part.shape {
        case .box(let size, _):
            shape = .box(size: size, center: .zero)
        case .cylinder(let radius, let height):
            shape = .cylinder(radius: radius, height: height)
        }
        guard isDrawable(shape) else { return nil }
        return USDNode(
            name: part.name,
            transform: pose(at: part.position, axis: part.rotationAxis, radians: part.rotationRadians),
            shape: shape,
            material: material(prefix: "Part", hex: part.material.colorHex, opacity: part.material.opacity)
        )
    }

    /// A part of a sampler. Rounded corners, the dished ring, and the slats of the fan grille are
    /// left out: a rounded block is drawn as a block, the grille as a disc, and the ring around the
    /// intake not at all, because as a solid disc it would hide the grille behind it. Sizes and
    /// places are the ones of the catalog.
    static func node(for part: SamplerPart) -> USDNode? {
        let shape: USDShape
        var turn = matrix_identity_float4x4
        switch part.shape {
        case .box(let size, _):
            shape = .box(size: size, center: .zero)
        case .roundedPrism(let size, _, _, _, _):
            shape = .box(size: size, center: .zero)
        case .cylinder(let radius, let height):
            shape = .cylinder(radius: radius, height: height)
        case .sphere(let radius):
            shape = .sphere(radius: radius)
        case .swirlGrille(_, let outerRadius, _, _, let thickness):
            shape = .cylinder(radius: outerRadius, height: thickness)
            // The grille faces +Z, and a cylinder stands along Y.
            turn = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0)))
        case .bevelRing:
            return nil
        }
        guard isDrawable(shape) else { return nil }
        return USDNode(
            name: part.name,
            transform: pose(at: part.position, axis: part.rotationAxis, radians: part.rotationRadians) * turn,
            shape: shape,
            material: material(prefix: "Sampler", hex: part.colorHex, opacity: part.opacity)
        )
    }

    /// False for a shape without a size, or with a size that is not a number.
    private static func isDrawable(_ shape: USDShape) -> Bool {
        let sizes: [Float]
        switch shape {
        case .box(let size, _): sizes = [size.x, size.y, size.z]
        case .rectangle(let width, let height): sizes = [width, height]
        case .cylinder(let radius, let height): sizes = [radius, height]
        case .sphere(let radius): sizes = [radius]
        }
        return sizes.allSatisfy { $0.isFinite && abs($0) > Drawing.smallestSize }
    }
}
