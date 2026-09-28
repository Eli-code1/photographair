import Foundation
import simd

/// Writes a `USDScene` as USD text (.usda). Text was chosen over the binary form because it can
/// be written without any 3D framework, read by a person, and compared in a test.
///
/// The file says meters and +Y up, which is the coordinate frame of the room scan, so no value
/// is converted on the way out.
enum USDAWriter {
    static let attributeNamespace = "indoorAirMapper"
    private static let materialsScopeName = "Materials"
    private static let indentUnit = "    "

    static func text(for scene: USDScene) -> String {
        let root = identifier(scene.rootName)
        var lines: [String] = []
        lines.append("#usda 1.0")
        lines.append("(")
        lines.append("\(indentUnit)defaultPrim = \(quoted(root))")
        lines.append("\(indentUnit)doc = \(quoted(scene.documentation))")
        lines.append("\(indentUnit)metersPerUnit = 1")
        lines.append("\(indentUnit)upAxis = \"Y\"")
        if !scene.layerData.isEmpty {
            lines.append("\(indentUnit)customLayerData = {")
            for entry in scene.layerData {
                lines.append("\(indentUnit)\(indentUnit)string \(identifier(entry.name)) = \(quoted(entry.value))")
            }
            lines.append("\(indentUnit)}")
        }
        lines.append(")")
        lines.append("")

        var metadata = ["kind = \"component\""]
        if let displayName = scene.displayName {
            metadata.append("displayName = \(quoted(displayName))")
        }
        lines.append("def Xform \(quoted(root)) (")
        lines += metadata.map { "\(indentUnit)\($0)" }
        lines.append(")")
        lines.append("{")
        let materials = uniqueMaterials(in: scene.children)
        if !materials.isEmpty {
            lines += materialLines(materials, root: root, depth: 1)
            lines.append("")
        }
        let children = uniquelyNamed(scene.children, reserved: [materialsScopeName])
        for (index, child) in children.enumerated() {
            lines += nodeLines(child, root: root, depth: 1)
            if index < children.count - 1 { lines.append("") }
        }
        lines.append("}")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Nodes

    private static func nodeLines(_ node: USDNode, root: String, depth: Int) -> [String] {
        let pad = String(repeating: indentUnit, count: depth)
        let inner = pad + indentUnit
        var lines: [String] = []

        var metadata: [String] = []
        if node.shape != nil, node.material != nil {
            metadata.append("prepend apiSchemas = [\"MaterialBindingAPI\"]")
        }
        if let displayName = node.displayName {
            metadata.append("displayName = \(quoted(displayName))")
        }
        let head = "\(pad)def \(typeName(of: node.shape)) \(quoted(identifier(node.name)))"
        if metadata.isEmpty {
            lines.append(head)
        } else {
            lines.append(head + " (")
            lines += metadata.map { "\(inner)\($0)" }
            lines.append("\(pad))")
        }
        lines.append("\(pad){")

        if let shape = node.shape {
            lines += shapeLines(shape).map { inner + $0 }
            if let material = node.material {
                // The plain color is for programs that draw no materials.
                lines.append("\(inner)color3f[] primvars:displayColor = [\(tuple(material.color))]")
                lines.append("\(inner)rel material:binding = </\(root)/\(materialsScopeName)/\(identifier(material.name))>")
            }
        }
        for attribute in node.attributes {
            lines.append("\(inner)custom string \(attributeNamespace):\(identifier(attribute.name)) = \(quoted(attribute.value))")
        }
        lines.append("\(inner)matrix4d xformOp:transform = \(matrix(node.transform))")
        lines.append("\(inner)uniform token[] xformOpOrder = [\"xformOp:transform\"]")

        let children = uniquelyNamed(node.children, reserved: [])
        for child in children {
            lines.append("")
            lines += nodeLines(child, root: root, depth: depth + 1)
        }
        lines.append("\(pad)}")
        return lines
    }

    private static func typeName(of shape: USDShape?) -> String {
        switch shape {
        case nil: return "Xform"
        case .box, .rectangle: return "Mesh"
        case .cylinder: return "Cylinder"
        case .sphere: return "Sphere"
        }
    }

    // MARK: Shapes

    private static func shapeLines(_ shape: USDShape) -> [String] {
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
    private static func boxMesh(size: SIMD3<Float>, center: SIMD3<Float>) -> (points: [SIMD3<Float>], normals: [SIMD3<Float>]) {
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

    private static func meshLines(points: [SIMD3<Float>], normals: [SIMD3<Float>], faceCount: Int, doubleSided: Bool) -> [String] {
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

    private static func uniqueMaterials(in nodes: [USDNode]) -> [USDMaterial] {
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

    private static func materialLines(_ materials: [USDMaterial], root: String, depth: Int) -> [String] {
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

    // MARK: Text

    /// Letters, digits, and underscores, not starting with a digit. Everything else becomes an
    /// underscore, so text that slipped into a name can never break the file.
    static func identifier(_ text: String) -> String {
        var result = String(text.unicodeScalars.map { scalar -> Character in
            let isPlain = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_")
            return isPlain ? Character(scalar) : "_"
        })
        if result.isEmpty { result = "_" }
        if let first = result.unicodeScalars.first, CharacterSet.decimalDigits.contains(first) {
            result = "_" + result
        }
        return result
    }

    /// Two nodes with the same name in one parent would be one node to a reader of the file,
    /// and the second would overwrite the first. A number is added to later ones.
    private static func uniquelyNamed(_ nodes: [USDNode], reserved: Set<String>) -> [USDNode] {
        var used = reserved
        return nodes.map { node in
            let base = identifier(node.name)
            var candidate = base
            var number = 2
            while used.contains(candidate) {
                candidate = "\(base)_\(number)"
                number += 1
            }
            used.insert(candidate)
            var renamed = node
            renamed.name = candidate
            return renamed
        }
    }

    /// Text the user typed, made safe inside double quotes. Line breaks and tabs are written as
    /// escapes, other control characters are dropped.
    static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value >= 0x20, scalar.value != 0x7F {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }

    private static let numberLocale = Locale(identifier: "en_US_POSIX")

    /// Six decimals (a thousandth of a millimeter), "." as the decimal separator on every
    /// device, no exponent, and no trailing zeros. A value that is not finite is written as 0,
    /// so one bad number cannot make the whole file unreadable.
    static func number(_ value: Float) -> String {
        guard value.isFinite else { return "0" }
        var text = String(format: "%.6f", locale: numberLocale, Double(value))
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    private static func tuple(_ vector: SIMD3<Float>) -> String {
        "(\(number(vector.x)), \(number(vector.y)), \(number(vector.z)))"
    }

    /// USD writes a matrix row by row and keeps the position in the last row. simd keeps it in
    /// the last column. The rows of one are the columns of the other, so each column is written
    /// as a row and the pose stays the same.
    private static func matrix(_ matrix: simd_float4x4) -> String {
        let columns = [matrix.columns.0, matrix.columns.1, matrix.columns.2, matrix.columns.3]
        let rows = columns.map { "(\(number($0.x)), \(number($0.y)), \(number($0.z)), \(number($0.w)))" }
        return "( \(rows.joined(separator: ", ")) )"
    }
}
