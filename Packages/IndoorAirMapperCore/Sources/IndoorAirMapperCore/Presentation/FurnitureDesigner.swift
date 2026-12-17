import Foundation
import simd

/// Muted, matte materials for drawn furniture, so it stays quieter than samplers and vents.
public enum FurnitureMaterial: String, CaseIterable, Sendable {
    case wood, darkWood, fabric, cushion, appliance, metal, screen, glass, ceramic, dark, painted, tableTop
    /// Task b108: the pane of a closed window (or one that doesn't open), filled so it reads as
    /// closed at a glance. A fixed soft blue, the same in light and dark.
    case closedPane

    public var colorHex: String {
        switch self {
        case .wood: return "#B48A60"
        case .darkWood: return "#7A5A3E"
        case .fabric: return "#8C8F94"
        case .cushion: return "#A4A7AB"
        case .appliance: return "#E6E5E1"
        case .metal: return "#9EA2A6"
        case .screen: return "#1E2024"
        case .glass: return "#BFD8E6"
        case .ceramic: return "#F2F2EF"
        case .dark: return "#2B2B2E"
        case .painted: return "#D8D4CC"
        // Task 45: a little stronger than the wood, because samplers stand on table tops.
        case .tableTop: return "#9A6A3E"
        case .closedPane: return "#8DB6DC"
        }
    }

    public var roughness: Float {
        switch self {
        case .glass, .screen, .closedPane: return 0.4
        case .metal: return 0.45
        default: return 0.8
        }
    }

    public var opacity: Float {
        switch self {
        case .glass: return 0.4
        case .closedPane: return 0.85
        default: return 1
        }
    }
}

public enum FurniturePartShape: Equatable, Sendable {
    case box(size: SIMD3<Float>, cornerRadius: Float)
    /// Axis along local +Y before the part's rotation.
    case cylinder(radius: Float, height: Float)
}

/// One piece of a drawn object, in the object's local frame: the measured box is centered on the
/// origin, +Y up, +Z toward the object's front as RoomPlan orients it.
public struct FurniturePart: Equatable, Sendable {
    public var name: String
    public var shape: FurniturePartShape
    public var position: SIMD3<Float>
    public var rotationAxis: SIMD3<Float>
    public var rotationRadians: Float
    public var material: FurnitureMaterial
}

public struct FurnitureModel: Equatable, Sendable {
    public var variant: String
    public var parts: [FurniturePart]
}

/// Which design, and which part sizes, draw a detected object. Every part stays inside the
/// object's measured box: the model is only a way to draw that box, never a new size or position.
public enum FurnitureDesigner {
    public static let stepHeightMeters: Float = 0.18

    public static func model(category: String, size: SIMD3<Float>, attributes: [String]) -> FurnitureModel {
        guard size.x.isFinite, size.y.isFinite, size.z.isFinite, size.min() > 0.001 else {
            return FurnitureModel(variant: "generic", parts: [part("body", from: -abs(clean(size)) / 2, to: abs(clean(size)) / 2, .painted)])
        }
        let builder = Builder(size: size, attributes: Set(attributes.map { $0.lowercased() }))
        switch category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "table": return builder.table()
        case "chair": return builder.chair()
        case "sofa": return builder.sofa()
        case "bed": return builder.bed()
        case "storage": return builder.storage()
        case "refrigerator": return builder.refrigerator()
        case "stove": return builder.oven(burners: true)
        case "oven": return builder.oven(burners: false)
        case "dishwasher": return builder.dishwasher()
        case "washerdryer": return builder.washer()
        case "sink": return builder.sink()
        case "toilet": return builder.toilet()
        case "bathtub": return builder.bathtub()
        case "television": return builder.television()
        case "fireplace": return builder.fireplace()
        case "stairs": return builder.stairs()
        default: return builder.generic()
        }
    }

    /// Every object's design keyed by object ID. Pure and `Sendable`, so a screen can run it off the
    /// main actor and only build meshes and entities there.
    public static func models(for objects: [RoomObject]) -> [UUID: FurnitureModel] {
        var result: [UUID: FurnitureModel] = [:]
        for object in objects {
            result[object.id] = model(category: object.category, size: object.dimensions.simd, attributes: object.attributes ?? [])
        }
        return result
    }

    /// A door leaf with a handle in a frame, or a framed window with a cross bar and see-through
    /// glass, filling a `width` x `height` opening `depth` thick, facing +Z.
    public static func openingParts(kind: SurfaceKind, width: Float, height: Float, depth: Float) -> [FurniturePart] {
        let half = SIMD3<Float>(max(width, 0), max(height, 0), max(depth, 0)) / 2
        let frame = min(0.05, half.x * 0.3, half.y * 0.3)
        var parts = [
            part("frameLeft", from: SIMD3(-half.x, -half.y, -half.z), to: SIMD3(-half.x + frame, half.y, half.z), .painted),
            part("frameRight", from: SIMD3(half.x - frame, -half.y, -half.z), to: SIMD3(half.x, half.y, half.z), .painted),
            part("frameTop", from: SIMD3(-half.x + frame, half.y - frame, -half.z), to: SIMD3(half.x - frame, half.y, half.z), .painted),
        ]
        switch kind {
        case .window:
            parts.append(part("frameBottom", from: SIMD3(-half.x + frame, -half.y, -half.z), to: SIMD3(half.x - frame, -half.y + frame, half.z), .painted))
            parts.append(part("glass", from: SIMD3(-half.x + frame, -half.y + frame, -half.z * 0.2), to: SIMD3(half.x - frame, half.y - frame, half.z * 0.2), .glass))
            let bar = frame * 0.5
            parts.append(part("barVertical", from: SIMD3(-bar / 2, -half.y + frame, -half.z * 0.5), to: SIMD3(bar / 2, half.y - frame, half.z * 0.5), .painted))
            parts.append(part("barHorizontal", from: SIMD3(-half.x + frame, -bar / 2, -half.z * 0.5), to: SIMD3(half.x - frame, bar / 2, half.z * 0.5), .painted))
        default:
            let leafFront = half.z * 0.6
            parts.append(part("leaf", from: SIMD3(-half.x + frame, -half.y, -leafFront), to: SIMD3(half.x - frame, half.y - frame, leafFront), .wood))
            let handleY = -half.y + min(1.0, half.y * 2 * 0.45)
            let handleX = half.x - frame - min(0.08, half.x * 0.3)
            let handleSize = SIMD3<Float>(min(0.12, half.x * 0.4), min(0.025, half.y * 0.1), half.z - leafFront)
            parts.append(part("handle", from: SIMD3(handleX - handleSize.x, handleY - handleSize.y / 2, leafFront), to: SIMD3(handleX, handleY + handleSize.y / 2, half.z), .metal))
        }
        return parts
    }

    // MARK: Helpers shared by the designs

    /// A count of parts (cushions, shelf boards, steps) from a share of the size, kept within `range` before it becomes a
    /// whole number: a damaged room file can give an object any finite size, and a count made first and limited after
    /// stopped the app on a huge one. Not a number counts as the fewest.
    static func count(_ value: Float, within range: ClosedRange<Int>) -> Int {
        guard !value.isNaN else { return range.lowerBound }
        return Int(min(max(value, Float(range.lowerBound)), Float(range.upperBound)))
    }

    static func clean(_ size: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(size.x.isFinite ? size.x : 0, size.y.isFinite ? size.y : 0, size.z.isFinite ? size.z : 0)
    }

    /// An axis-aligned box between two corners, in either order.
    static func part(_ name: String, from a: SIMD3<Float>, to b: SIMD3<Float>, _ material: FurnitureMaterial, cornerRadius: Float = 0) -> FurniturePart {
        let low = simd_min(a, b), high = simd_max(a, b)
        let size = high - low
        return FurniturePart(name: name, shape: .box(size: size, cornerRadius: min(cornerRadius, size.min() / 2)), position: (low + high) / 2,
                             rotationAxis: SIMD3(0, 1, 0), rotationRadians: 0, material: material)
    }

    static func cylinder(_ name: String, center: SIMD3<Float>, radius: Float, height: Float, _ material: FurnitureMaterial, facingFront: Bool = false) -> FurniturePart {
        FurniturePart(name: name, shape: .cylinder(radius: max(radius, 0), height: max(height, 0)), position: center,
                      rotationAxis: SIMD3(1, 0, 0), rotationRadians: facingFront ? .pi / 2 : 0, material: material)
    }
}
