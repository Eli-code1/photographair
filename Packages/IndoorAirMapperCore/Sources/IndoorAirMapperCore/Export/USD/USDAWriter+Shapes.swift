import Foundation
import simd

// How shapes and materials are written.
extension USDAWriter {
    // MARK: Shapes

    static func shapeLines(_ shape: USDShape) -> [String] {
        switch shape {
        case .sphere(let radius):
            let r = abs(radius)
            return [
                "double radius = \(number(r))",
                "float3[] extent = [\(tuple(SIMD3(-r, -r, -r))), \(tuple(SIMD3(r, r, r)))]",
            ]
        case .cylinder(let radius, let height):
            let r = abs(radius)
            let half = abs(height) / 2
            return [
                "uniform token axis = \"Y\"",
                "double height = \(number(abs(height)))",
                "double radius = \(number(r))",
                "float3[] extent = [\(tuple(SIMD3(-r, -half, -r))), \(tuple(SIMD3(r, half, r)))]",
            ]
        case .rectangle(let width, let height):
            let x = abs(width) / 2
            let y = abs(height) / 2
            let points = [SIMD3<Float>(-x, -y, 0), SIMD3(x, -y, 0), SIMD3(x, y, 0), SIMD3(-x, y, 0)]
            return meshLines(points: points, normals: Array(repeating: SIMD3<Float>(0, 0, 1), count: 4), faceCount: 1, doubleSided: true)
        case .box(let size, let center):
            let box = boxMesh(size: simd_abs(size), center: center)
            return meshLines(points: box.points, normals: box.normals, faceCount: 6, doubleSided: false)
        }
    }

    /// Four points per face, not eight shared corners. Shared corners would get one blended
    /// normal each, and the box would be shaded like a ball.
    static func boxMesh(size: SIMD3<Float>, center: SIMD3<Float>) -> (points: [SIMD3<Float>], normals: [SIMD3<Float>]) {
        let half = size / 2
        // For each face: its normal and the two axes that span it, in an order that makes the
        // corners run counter-clockwise when seen from outside.
        let faces: [(normal: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>)] = [
            (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)),
            (SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0)),
            (SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 0)),
            (SIMD3(0, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)),
            (SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 1, 0)),
            (SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0)),
        ]
        var points: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        for face in faces {
            for (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                points.append(center + (face.normal + face.u * a + face.v * b) * half)
                normals.append(face.normal)
            }
        }
        return (points, normals)
    }

    static func meshLines(points: [SIMD3<Float>], normals: [SIMD3<Float>], faceCount: Int, doubleSided: Bool) -> [String] {
        var minimum = points.first ?? .zero
        var maximum = minimum
        for point in points {
            minimum = simd_min(minimum, point)
            maximum = simd_max(maximum, point)
        }
        let indices = (0..<(faceCount * 4)).map(String.init).joined(separator: ", ")
        var lines: [String] = []
        if doubleSided {
            lines.append("uniform bool doubleSided = 1")
        }
        lines += [
            "float3[] extent = [\(tuple(minimum)), \(tuple(maximum))]",
            "int[] faceVertexCounts = [\(Array(repeating: "4", count: faceCount).joined(separator: ", "))]",
            "int[] faceVertexIndices = [\(indices)]",
            "normal3f[] normals = [\(normals.map(tuple).joined(separator: ", "))] (",
            "\(indentUnit)interpolation = \"vertex\"",
            ")",
            "point3f[] points = [\(points.map(tuple).joined(separator: ", "))]",
            // Without this a program may round the corners of every box.
            "uniform token subdivisionScheme = \"none\"",
        ]
        return lines
    }

    // MARK: Materials

    static func uniqueMaterials(in nodes: [USDNode]) -> [USDMaterial] {
        var found: [USDMaterial] = []
        var names = Set<String>()
        func visit(_ node: USDNode) {
            if node.shape != nil, let material = node.material, names.insert(identifier(material.name)).inserted {
                found.append(material)
            }
            node.children.forEach(visit)
        }
        nodes.forEach(visit)
        return found
    }

    static func materialLines(_ materials: [USDMaterial], root: String, depth: Int) -> [String] {
        let pad = String(repeating: indentUnit, count: depth)
        let one = pad + indentUnit
        let two = one + indentUnit
        var lines = ["\(pad)def Scope \(quoted(materialsScopeName))", "\(pad){"]
        for (index, material) in materials.enumerated() {
            let name = identifier(material.name)
            let path = "/\(root)/\(materialsScopeName)/\(name)"
            lines += [
                "\(one)def Material \(quoted(name))",
                "\(one){",
                "\(two)token outputs:surface.connect = <\(path)/Shader.outputs:surface>",
                "",
                "\(two)def Shader \"Shader\"",
                "\(two){",
                "\(two)\(indentUnit)uniform token info:id = \"UsdPreviewSurface\"",
                "\(two)\(indentUnit)color3f inputs:diffuseColor = \(tuple(simd_clamp(material.color, .zero, SIMD3(repeating: 1))))",
                "\(two)\(indentUnit)float inputs:metallic = 0",
                "\(two)\(indentUnit)float inputs:opacity = \(number(min(max(material.opacity, 0), 1)))",
                "\(two)\(indentUnit)float inputs:roughness = 0.9",
                "\(two)\(indentUnit)token outputs:surface",
                "\(two)}",
                "\(one)}",
            ]
            if index < materials.count - 1 { lines.append("") }
        }
        lines.append("\(pad)}")
        return lines
    }
}
