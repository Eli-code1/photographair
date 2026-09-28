import Foundation
import simd

/// Writes a `USDScene` as USD text (.usda). Text was chosen over the binary form because it can
/// be written without any 3D framework, read by a person, and compared in a test.
///
/// The file says meters and +Y up, which is the coordinate frame of the room scan, so no value
/// is converted on the way out.
enum USDAWriter {
    static let attributeNamespace = "indoorAirMapper"
    static let materialsScopeName = "Materials"
    static let indentUnit = "    "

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

    static func tuple(_ vector: SIMD3<Float>) -> String {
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
