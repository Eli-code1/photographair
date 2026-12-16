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

    /// One per drawing: a kind on its own feet, and on its tripod where that looks different.
    private static var prototypes: [String: Entity] = [:]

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
        let key = description.kind.rawValue + (description.isOnTripod ? ".tripod" : "")
        if let cached = prototypes[key] { return cached }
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
        prototypes[key] = parts
        return parts
    }

    private static func material(for part: SamplerPart) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color(part.colorHex))
        material.roughness = .init(floatLiteral: part.roughness)
        material.metallic = .init(floatLiteral: part.metallic)
        if part.opacity < 1 {
            material.blending = .transparent(opacity: .init(floatLiteral: part.opacity))
        }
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
        case let .roundedPrism(size, cornerRadius, edgeRadius, frontHole, backHole):
            return roundedPrism(size: size, cornerRadius: cornerRadius, edgeRadius: edgeRadius, frontHole: frontHole, backHole: backHole)
        case let .bevelRing(innerRadius, outerRadius, depth):
            return bevelRing(innerRadius: innerRadius, outerRadius: outerRadius, depth: depth, segments: 48)
        case let .swirlGrille(hubRadius, outerRadius, slatCount, sweepRadians, thickness):
            return swirlGrille(hubRadius: hubRadius, outerRadius: outerRadius, slatCount: slatCount, sweepRadians: sweepRadians, thickness: thickness)
        }
    }

    /// A box with every edge and corner rounded. Each face is a grid whose lines bunch up in the
    /// rounded band; each grid point is pushed out from the inner box by `radius`, which gives the
    /// exact rounded surface and its normal.
    static func roundedBox(size: SIMD3<Float>, radius: Float, bandSteps: Int) -> MeshResource? {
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
    static func cylinder(radius: Float, height: Float, segments: Int) -> MeshResource? {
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

    /// A rounded rectangle outline, counter-clockwise, centered on the origin.
    private static func roundedRectangle(half: SIMD2<Float>, radius: Float, segmentsPerCorner: Int) -> [SIMD2<Float>] {
        let r = max(min(radius, half.min()), 0)
        let centers = [SIMD2(half.x - r, half.y - r), SIMD2(-half.x + r, half.y - r), SIMD2(-half.x + r, -half.y + r), SIMD2(half.x - r, -half.y + r)]
        var points: [SIMD2<Float>] = []
        // Straight edges are split too, so a hole cut toward the outline stays round.
        let edgeSteps = 6
        for (corner, center) in centers.enumerated() {
            for step in 0...segmentsPerCorner {
                let angle = (Float(corner) + Float(step) / Float(segmentsPerCorner)) * .pi / 2
                points.append(center + r * SIMD2(cos(angle), sin(angle)))
            }
            let end = points[points.count - 1]
            let nextCenter = centers[(corner + 1) % 4]
            let nextAngle = Float(corner + 1) * .pi / 2
            let nextStart = nextCenter + r * SIMD2(cos(nextAngle), sin(nextAngle))
            for step in 1..<edgeSteps {
                points.append(end + (nextStart - end) * Float(step) / Float(edgeSteps))
            }
        }
        return points
    }

    /// Outward normal of each outline point, averaged from its two edges.
    private static func outlineNormals(_ outline: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let count = outline.count
        return (0..<count).map { index in
            let previous = outline[(index + count - 1) % count], next = outline[(index + 1) % count]
            let edge = next - previous
            let length = simd_length(edge)
            return length > 1e-7 ? SIMD2(edge.y / length, -edge.x / length) : SIMD2(0, 0)
        }
    }

    /// Rings of the outline from back to front: the side wall, then a quarter-round fillet into
    /// the flat front and back faces, closed with flat caps (each with its round hole, if any).
    private static func roundedPrism(size: SIMD3<Float>, cornerRadius: Float, edgeRadius: Float, frontHole: SIMD3<Float>, backHole: SIMD3<Float>) -> MeshResource? {
        let half = size / 2
        let fillet = max(min(edgeRadius, half.z, cornerRadius), 0)
        let base = roundedRectangle(half: SIMD2(half.x, half.y), radius: cornerRadius, segmentsPerCorner: 12)
        let baseNormals = outlineNormals(base)
        let steps = fillet > 0 ? 4 : 1
        // (z, inset, side weight, front weight) per ring, back cap edge to front cap edge.
        var rings: [(z: Float, inset: Float, side: Float, face: Float)] = []
        for step in stride(from: steps, through: 0, by: -1) {
            let angle = Float(step) / Float(steps) * .pi / 2
            rings.append((-half.z + fillet - fillet * sin(angle), fillet * (1 - cos(angle)), cos(angle), -sin(angle)))
        }
        for step in 0...steps {
            let angle = Float(step) / Float(steps) * .pi / 2
            rings.append((half.z - fillet + fillet * sin(angle), fillet * (1 - cos(angle)), cos(angle), sin(angle)))
        }
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let count = UInt32(base.count)
        for ring in rings {
            for (point, normal) in zip(base, baseNormals) {
                let inset = point - normal * ring.inset
                positions.append(SIMD3(inset.x, inset.y, ring.z))
                normals.append(simd_normalize(SIMD3(normal.x * ring.side, normal.y * ring.side, ring.face)))
            }
        }
        for ring in 0..<UInt32(rings.count - 1) {
            for index in 0..<count {
                let a = ring * count + index, b = ring * count + (index + 1) % count
                let c = b + count, d = a + count
                indices += [a, b, c, a, c, d]
            }
        }
        for (ringIndex, z, faceNormal) in [(0, -half.z, Float(-1)), (rings.count - 1, half.z, Float(1))] {
            let center = UInt32(positions.count)
            positions.append(SIMD3(0, 0, z))
            normals.append(SIMD3(0, 0, faceNormal))
            let start = UInt32(positions.count)
            for index in 0..<Int(count) {
                positions.append(positions[ringIndex * Int(count) + index])
                normals.append(SIMD3(0, 0, faceNormal))
            }
            let hole = faceNormal > 0 ? frontHole : backHole
            if hole.z > 0 {
                // A strip from the outline in to a circle, each outline point paired with the circle
                // point in the same direction from the hole center, so the face gets a round hole.
                let holeCenter = SIMD2<Float>(hole.x, hole.y)
                let inner = UInt32(positions.count)
                for index in 0..<Int(count) {
                    let outline = positions[ringIndex * Int(count) + index]
                    let direction = simd_normalize(SIMD2(outline.x, outline.y) - holeCenter)
                    let point = holeCenter + direction * hole.z
                    positions.append(SIMD3(point, z))
                    normals.append(SIMD3(0, 0, faceNormal))
                }
                for index in 0..<count {
                    let a = start + index, b = start + (index + 1) % count
                    let c = inner + (index + 1) % count, d = inner + index
                    indices += faceNormal > 0 ? [a, b, c, a, c, d] : [a, c, b, a, d, c]
                }
                continue
            }
            for index in 0..<count {
                let a = start + index, b = start + (index + 1) % count
                indices += faceNormal > 0 ? [center, a, b] : [center, b, a]
            }
        }
        return mesh(positions: positions, normals: normals, indices: indices, name: "roundedPrism")
    }

    /// A flat triangle lying in the XZ plane, facing up, its tip at +Z `length` from its base edge.
    static func flatWedge(length: Float, width: Float) -> MeshResource? {
        let positions: [SIMD3<Float>] = [SIMD3(-width / 2, 0, 0), SIMD3(width / 2, 0, 0), SIMD3(0, 0, length)]
        return mesh(positions: positions, normals: Array(repeating: SIMD3(0, 1, 0), count: 3), indices: [0, 2, 1], name: "flatWedge")
    }

    /// A flat annulus lying in the XZ plane, facing up.
    static func flatRing(innerRadius: Float, outerRadius: Float) -> MeshResource? {
        let segments = 48
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for (outer, inner) in zip(circle(radius: outerRadius, segments: segments), circle(radius: innerRadius, segments: segments)) {
            positions += [SIMD3(outer.x, 0, outer.y), SIMD3(inner.x, 0, inner.y)]
            normals += [SIMD3(0, 1, 0), SIMD3(0, 1, 0)]
        }
        // The line review of 2026-12-16: wound counter-clockwise seen from above, so the ring faces up as its normals
        // do. It was wound the other way, and an unlit material culls back faces, so from above it wasn't drawn.
        for index in 0..<UInt32(segments) {
            let next = (index + 1) % UInt32(segments)
            indices += [index * 2, next * 2 + 1, next * 2, index * 2, index * 2 + 1, next * 2 + 1]
        }
        return mesh(positions: positions, normals: normals, indices: indices, name: "flatRing")
    }

    /// A cone band from the outer edge at the front to the inner edge `depth` behind it.
    private static func bevelRing(innerRadius: Float, outerRadius: Float, depth: Float, segments: Int) -> MeshResource? {
        let outer = circle(radius: outerRadius, segments: segments)
        let inner = circle(radius: innerRadius, segments: segments)
        let slope = depth / max(outerRadius - innerRadius, 1e-5)
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for index in 0..<segments {
            let direction = simd_normalize(outer[index])
            let normal = simd_normalize(SIMD3(-direction.x * slope, -direction.y * slope, 1))
            positions += [SIMD3(outer[index], depth / 2), SIMD3(inner[index], -depth / 2)]
            normals += [normal, normal]
        }
        for index in 0..<UInt32(segments) {
            let next = (index + 1) % UInt32(segments)
            let a = index * 2, b = a + 1, c = next * 2 + 1, d = next * 2
            indices += [a, b, c, a, c, d]
        }
        return mesh(positions: positions, normals: normals, indices: indices, name: "bevelRing")
    }

    /// Hub disc, rim band, and curved slats, all flat at the front of a thin slab. Each slat runs
    /// from hub to rim while its angle advances by `sweepRadians`, half a pitch wide, so the gaps
    /// match the slats.
    private static func swirlGrille(hubRadius: Float, outerRadius: Float, slatCount: Int, sweepRadians: Float, thickness: Float) -> MeshResource? {
        guard slatCount > 0, outerRadius > hubRadius else { return nil }
        let front = thickness / 2
        let rimInner = outerRadius - 0.0018
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        let facing = SIMD3<Float>(0, 0, 1)

        func quad(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>, z: Float) {
            let base = UInt32(positions.count)
            positions += [SIMD3(a, z), SIMD3(b, z), SIMD3(c, z), SIMD3(d, z)]
            normals += [facing, facing, facing, facing]
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }

        let ringSegments = 40
        let hubOuter = circle(radius: hubRadius, segments: ringSegments)
        let rimOutline = circle(radius: outerRadius, segments: ringSegments)
        let rimInside = circle(radius: rimInner, segments: ringSegments)
        let hubCenter = UInt32(positions.count)
        positions.append(SIMD3(0, 0, front))
        normals.append(facing)
        for point in hubOuter {
            positions.append(SIMD3(point, front))
            normals.append(facing)
        }
        for index in 0..<UInt32(ringSegments) {
            indices += [hubCenter, hubCenter + 1 + index, hubCenter + 1 + (index + 1) % UInt32(ringSegments)]
        }
        for index in 0..<ringSegments {
            let next = (index + 1) % ringSegments
            quad(rimInside[index], rimOutline[index], rimOutline[next], rimInside[next], z: front)
        }

        let pitch = 2 * Float.pi / Float(slatCount)
        let halfWidth = pitch / 4
        let steps = 6
        for slat in 0..<slatCount {
            let start = Float(slat) * pitch
            for step in 0..<steps {
                let t0 = Float(step) / Float(steps), t1 = Float(step + 1) / Float(steps)
                let r0 = hubRadius * 0.9 + (rimInner + 0.0005 - hubRadius * 0.9) * t0
                let r1 = hubRadius * 0.9 + (rimInner + 0.0005 - hubRadius * 0.9) * t1
                let a0 = start + sweepRadians * t0, a1 = start + sweepRadians * t1
                func point(_ radius: Float, _ angle: Float) -> SIMD2<Float> { radius * SIMD2(cos(angle), sin(angle)) }
                quad(point(r0, a0 - halfWidth), point(r1, a1 - halfWidth), point(r1, a1 + halfWidth), point(r0, a0 + halfWidth), z: front)
            }
        }
        return mesh(positions: positions, normals: normals, indices: indices, name: "swirlGrille")
    }
}
