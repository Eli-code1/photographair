import RealityKit
import simd

/// Collects thin tubes and cones into one triangle mesh, so a whole pathway (or a whole layer of arrows)
/// is a single entity instead of one entity per segment. Each triangle carries a material index, which is
/// how a pathway fades toward its end inside one mesh.
struct AirflowMeshBuilder {
    private static let sides = 6
    private var positions: [SIMD3<Float>] = []
    private var indices: [UInt32] = []
    private var faceMaterials: [UInt32] = []

    var isEmpty: Bool { indices.isEmpty }

    /// A tube through `points`. `material(i)` picks the material of the segment from point i to point i + 1.
    mutating func addTube(through points: [SIMD3<Float>], radius: Float, material: (Int) -> UInt32) {
        guard points.count >= 2 else { return }
        var normal = Self.perpendicular(to: points[1] - points[0])
        var rings: [UInt32] = []
        for index in points.indices {
            let before = index > 0 ? points[index] - points[index - 1] : points[1] - points[0]
            let after = index < points.count - 1 ? points[index + 1] - points[index] : before
            let incoming = Self.unit(before) ?? SIMD3<Float>(0, 1, 0)
            let tangent = Self.unit(incoming + (Self.unit(after) ?? incoming)) ?? incoming
            // Carrying the previous ring's normal along keeps the tube from twisting where the pathway turns.
            normal = Self.unit(normal - simd_dot(normal, tangent) * tangent) ?? Self.perpendicular(to: tangent)
            rings.append(addRing(center: points[index], normal: normal, binormal: simd_cross(tangent, normal), radius: radius))
        }
        for segment in 0..<(points.count - 1) {
            let materialIndex = material(segment)
            for side in 0..<Self.sides {
                let next = (side + 1) % Self.sides
                let a = rings[segment] + UInt32(side)
                let b = rings[segment] + UInt32(next)
                let c = rings[segment + 1] + UInt32(next)
                let d = rings[segment + 1] + UInt32(side)
                // Counterclockwise seen from outside, so the outer faces are the front faces.
                addTriangle(a, b, d, material: materialIndex)
                addTriangle(b, c, d, material: materialIndex)
            }
        }
    }

    /// A cone with its tip at `tip`, pointing along `direction`.
    mutating func addCone(tip: SIMD3<Float>, direction: SIMD3<Float>, height: Float, radius: Float, material: UInt32) {
        guard let axis = Self.unit(direction) else { return }
        let baseCenter = tip - axis * height
        let normal = Self.perpendicular(to: axis)
        let ring = addRing(center: baseCenter, normal: normal, binormal: simd_cross(axis, normal), radius: radius)
        let tipIndex = UInt32(positions.count)
        positions.append(tip)
        let centerIndex = UInt32(positions.count)
        positions.append(baseCenter)
        for side in 0..<Self.sides {
            let a = ring + UInt32(side)
            let b = ring + UInt32((side + 1) % Self.sides)
            addTriangle(a, b, tipIndex, material: material)
            addTriangle(b, a, centerIndex, material: material)
        }
    }

    /// A flat dot lying on a horizontal floor, seen from above and below.
    mutating func addFloorDot(center: SIMD3<Float>, radius: Float, material: UInt32) {
        addDot(center: center, facing: SIMD3<Float>(0, 1, 0), radius: radius, material: material)
    }

    /// A flat dot in the plane with normal `facing`, seen from both sides.
    mutating func addDot(center: SIMD3<Float>, facing: SIMD3<Float>, radius: Float, material: UInt32) {
        let normal = Self.perpendicular(to: facing)
        let binormal = simd_normalize(simd_cross(Self.unit(facing) ?? SIMD3<Float>(0, 1, 0), normal))
        let ring = addRing(center: center, normal: normal, binormal: binormal, radius: radius)
        let centerIndex = UInt32(positions.count)
        positions.append(center)
        for side in 0..<Self.sides {
            let a = ring + UInt32(side)
            let b = ring + UInt32((side + 1) % Self.sides)
            addTriangle(centerIndex, b, a, material: material)
            addTriangle(centerIndex, a, b, material: material)
        }
    }

    @MainActor func modelEntity(materials: [any RealityKit.Material]) -> ModelEntity? {
        guard !isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "airflow")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        descriptor.materials = .perFace(faceMaterials)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        return ModelEntity(mesh: mesh, materials: materials)
    }

    private mutating func addRing(center: SIMD3<Float>, normal: SIMD3<Float>, binormal: SIMD3<Float>, radius: Float) -> UInt32 {
        let start = UInt32(positions.count)
        for side in 0..<Self.sides {
            let angle = 2 * Float.pi * Float(side) / Float(Self.sides)
            positions.append(center + radius * (cos(angle) * normal + sin(angle) * binormal))
        }
        return start
    }

    private mutating func addTriangle(_ a: UInt32, _ b: UInt32, _ c: UInt32, material: UInt32) {
        indices += [a, b, c]
        faceMaterials.append(material)
    }

    private static func unit(_ vector: SIMD3<Float>) -> SIMD3<Float>? {
        let length = simd_length(vector)
        guard length.isFinite, length > 1e-6 else { return nil }
        return vector / length
    }

    private static func perpendicular(to direction: SIMD3<Float>) -> SIMD3<Float> {
        let axis = unit(direction) ?? SIMD3<Float>(0, 1, 0)
        let reference = abs(axis.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        return simd_normalize(simd_cross(axis, reference))
    }
}
