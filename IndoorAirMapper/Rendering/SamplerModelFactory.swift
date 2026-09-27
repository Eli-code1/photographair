import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Builds a sampler illustration from the package's part list. Plain entities only, so the same
/// model works in the review's `RealityView`, the debug preview, and a live AR view alike.
///
/// The returned entity's origin is the base center of the device, +Y up and +Z toward its front.
/// A child named `intakeName` sits at the air intake. Each model's meshes are built once and every
/// later call returns a clone, which shares the mesh and material resources.
@MainActor
enum SamplerModelFactory {
    static let intakeName = "intake"
    static let partsName = "parts"

    private static var prototypes: [SamplerKind: Entity] = [:]

    static func makeEntity(for description: SamplerModelDescription, scale: Float = 1) -> Entity {
        let root = Entity()
        root.name = "samplerModel.\(description.kind.rawValue)"
        let parts = prototype(for: description).clone(recursive: true)
        parts.scale = SIMD3<Float>(repeating: scale)
        root.addChild(parts)

        let intake = Entity()
        intake.name = intakeName
        intake.position = description.intakePoint * scale
        root.addChild(intake)
        return root
    }

    /// Triangles in one model, for the performance budget (about 5,000 per model).
    static func triangleCount(of entity: Entity) -> Int {
        var count = 0
        var stack = [entity]
        while let current = stack.popLast() {
            if let mesh = (current as? ModelEntity)?.model?.mesh {
                for model in mesh.contents.models {
                    for part in model.parts {
                        count += (part.triangleIndices?.count ?? 0) / 3
                    }
                }
            }
            stack.append(contentsOf: current.children)
        }
        return count
    }

    /// The catalog's hex colors, drawn as sRGB. A malformed color would be a catalog bug caught by
    /// its tests; gray keeps the part visible rather than dropping it.
    static func color(_ hex: String) -> UIColor {
        guard let rgb = ColorHex.rgb(hex) else { return UIColor(white: 0.5, alpha: 1) }
        return UIColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
    }

    private static func prototype(for description: SamplerModelDescription) -> Entity {
        if let cached = prototypes[description.kind] { return cached }
        let parts = Entity()
        parts.name = partsName
        for part in description.parts {
            guard let mesh = mesh(for: part.shape) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [material(for: part)])
            entity.name = part.name
            entity.position = part.position
            if part.rotationRadians != 0, simd_length(part.rotationAxis) > 0 {
                entity.orientation = simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis))
            }
            parts.addChild(entity)
        }
        prototypes[description.kind] = parts
        return parts
    }

    private static func material(for part: SamplerPart) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color(part.colorHex))
        material.roughness = .init(floatLiteral: part.roughness)
        material.metallic = .init(floatLiteral: part.metallic)
        // The generated flat meshes are seen from both sides in the review's orbit camera.
        material.faceCulling = .none
        return material
    }

    private static func mesh(for shape: SamplerPartShape) -> MeshResource? {
        switch shape {
        case let .box(size, cornerRadius):
            // RealityKit's rounded box is about 13,000 triangles; this one is under 600.
            guard cornerRadius > 0 else { return .generateBox(size: size) }
            return roundedBox(size: size, radius: min(cornerRadius, size.min() / 2), bandSteps: 3)
        case let .cylinder(radius, height):
            return cylinder(radius: radius, height: height, segments: 32)
        case let .sphere(radius):
            return .generateSphere(radius: radius)
        case let .ring(innerRadius, outerRadius, thickness):
            let segments = 32
            return extrudedBand(
                outer: circle(radius: outerRadius, segments: segments),
                inner: circle(radius: innerRadius, segments: segments),
                thickness: thickness
            )
        case let .paddle(width, height, thickness, border):
            return extrudedBand(
                outer: paddleOutline(width: width, height: height, inset: 0),
                inner: paddleOutline(width: width, height: height, inset: border),
                thickness: thickness
            )
        }
    }

    /// A box with every edge and corner rounded. Each face is a grid whose lines bunch up in the
    /// rounded band; each grid point is pushed out from the inner box by `radius`, which gives the
    /// exact rounded surface and its normal.
    private static func roundedBox(size: SIMD3<Float>, radius: Float, bandSteps: Int) -> MeshResource? {
        let half = size / 2
        let inner = half - radius
        func samples(_ axis: Int) -> [Float] {
            let band = (1...bandSteps).map { radius * tan(Float($0) / Float(bandSteps) * .pi / 4) }
            return band.reversed().map { -inner[axis] - $0 } + [-inner[axis], inner[axis]] + band.map { inner[axis] + $0 }
        }
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for axis in 0..<3 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            let us = samples(u), vs = samples(v)
            for sign in [Float(-1), 1] {
                let base = UInt32(positions.count)
                for vValue in vs {
                    for uValue in us {
                        var point = SIMD3<Float>(repeating: 0)
                        point[axis] = sign * half[axis]
                        point[u] = uValue
                        point[v] = vValue
                        let core = simd_clamp(point, -inner, inner)
                        let normal = simd_normalize(point - core)
                        positions.append(core + normal * radius)
                        normals.append(normal)
                    }
                }
                let columns = UInt32(us.count)
                for row in 0..<UInt32(vs.count - 1) {
                    for column in 0..<(columns - 1) {
                        let a = base + row * columns + column
                        let b = a + 1, c = a + columns + 1, d = a + columns
                        indices += sign > 0 ? [a, b, c, a, c, d] : [a, c, b, a, d, c]
                    }
                }
            }
        }
        return mesh(positions: positions, normals: normals, indices: indices, name: "roundedBox")
    }

    /// Axis along +Y, centered on the origin, with flat caps.
    private static func cylinder(radius: Float, height: Float, segments: Int) -> MeshResource? {
        let top = height / 2
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let ring = circle(radius: radius, segments: segments)
        for index in 0..<segments {
            let next = (index + 1) % segments
            let p0 = ring[index], p1 = ring[next]
            let base = UInt32(positions.count)
            positions += [SIMD3(p0.x, -top, p0.y), SIMD3(p1.x, -top, p1.y), SIMD3(p1.x, top, p1.y), SIMD3(p0.x, top, p0.y)]
            let n0 = simd_normalize(SIMD3(p0.x, 0, p0.y)), n1 = simd_normalize(SIMD3(p1.x, 0, p1.y))
            normals += [n0, n1, n1, n0]
            indices += [base, base + 2, base + 1, base, base + 3, base + 2]
        }
        for (y, normal) in [(top, SIMD3<Float>(0, 1, 0)), (-top, SIMD3<Float>(0, -1, 0))] {
            let center = UInt32(positions.count)
            positions.append(SIMD3(0, y, 0))
            normals.append(normal)
            for point in ring {
                positions.append(SIMD3(point.x, y, point.y))
                normals.append(normal)
            }
            for index in 0..<UInt32(segments) {
                let a = center + 1 + index, b = center + 1 + (index + 1) % UInt32(segments)
                indices += y > 0 ? [center, b, a] : [center, a, b]
            }
        }
        return mesh(positions: positions, normals: normals, indices: indices, name: "cylinder")
    }

    private static func mesh(positions: [SIMD3<Float>], normals: [SIMD3<Float>], indices: [UInt32], name: String) -> MeshResource? {
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    private static func circle(radius: Float, segments: Int) -> [SIMD2<Float>] {
        (0..<segments).map { index in
            let angle = Float(index) / Float(segments) * 2 * .pi
            return radius * SIMD2(cos(angle), sin(angle))
        }
    }

    /// Counter-clockwise outline of the cassette, centered on its box: flat top, straight sides,
    /// a half-round bottom. The outer and inset outlines have matching points, so the band
    /// between them is a simple strip.
    private static func paddleOutline(width: Float, height: Float, inset: Float) -> [SIMD2<Float>] {
        let half = width / 2 - inset
        let top = height / 2 - inset
        let arcCenterY = -height / 2 + width / 2
        var points: [SIMD2<Float>] = []
        let straight = 6
        let arc = 24
        for index in 0..<straight {  // top, right to left
            let t = Float(index) / Float(straight)
            points.append(SIMD2(half - 2 * half * t, top))
        }
        for index in 0..<straight {  // left side, top to arc
            let t = Float(index) / Float(straight)
            points.append(SIMD2(-half, top + (arcCenterY - top) * t))
        }
        for index in 0..<arc {  // bottom half circle, left to right
            let angle = Float.pi + Float(index) / Float(arc) * .pi
            points.append(SIMD2(0, arcCenterY) + half * SIMD2(cos(angle), sin(angle)))
        }
        for index in 0..<straight {  // right side, arc to top
            let t = Float(index) / Float(straight)
            points.append(SIMD2(half, arcCenterY + (top - arcCenterY) * t))
        }
        return points
    }

    /// A flat band between two closed outlines, `thickness` deep along Z, with front, back, and
    /// both edge walls. Nil when the outlines do not match.
    private static func extrudedBand(outer: [SIMD2<Float>], inner: [SIMD2<Float>], thickness: Float) -> MeshResource? {
        guard outer.count == inner.count, outer.count >= 3 else { return nil }
        let count = outer.count
        let front = thickness / 2
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, normal: SIMD3<Float>) {
            let base = UInt32(positions.count)
            positions += [a, b, c, d]
            normals += [normal, normal, normal, normal]
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }

        for index in 0..<count {
            let next = (index + 1) % count
            let o0 = outer[index], o1 = outer[next], i0 = inner[index], i1 = inner[next]
            quad(SIMD3(o0, front), SIMD3(o1, front), SIMD3(i1, front), SIMD3(i0, front), normal: SIMD3(0, 0, 1))
            quad(SIMD3(i0, -front), SIMD3(i1, -front), SIMD3(o1, -front), SIMD3(o0, -front), normal: SIMD3(0, 0, -1))
            let outward = edgeNormal(from: o0, to: o1)
            quad(SIMD3(o0, -front), SIMD3(o1, -front), SIMD3(o1, front), SIMD3(o0, front), normal: outward)
            quad(SIMD3(i0, front), SIMD3(i1, front), SIMD3(i1, -front), SIMD3(i0, -front), normal: -edgeNormal(from: i0, to: i1))
        }

        return mesh(positions: positions, normals: normals, indices: indices, name: "band")
    }

    /// Outward normal of a counter-clockwise outline edge.
    private static func edgeNormal(from a: SIMD2<Float>, to b: SIMD2<Float>) -> SIMD3<Float> {
        let edge = b - a
        let length = simd_length(edge)
        guard length > 1e-7 else { return SIMD3(0, 0, 1) }
        return SIMD3(edge.y / length, -edge.x / length, 0)
    }
}
