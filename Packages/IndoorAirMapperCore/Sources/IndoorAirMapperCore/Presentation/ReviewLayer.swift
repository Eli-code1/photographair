import Foundation

/// The "Show" toggles of the 3D review (spec §54), with "Chairs" apart from "Furniture" since task 45. Each switches one or more named category
/// entities in the scene, so hiding a layer never rebuilds or moves anything.
public enum ReviewLayer: String, CaseIterable, Sendable, Identifiable {
    case walls, doors, windows, furniture, chairs, samplers, hvac, airflow

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .walls: return "Walls"
        case .doors: return "Doors"
        case .windows: return "Windows"
        case .furniture: return "Furniture"
        case .chairs: return "Chairs"
        case .samplers: return "Samplers"
        case .hvac: return AppWords.ventsLayer
        case .airflow: return "Airflow estimate"
        }
    }

    /// Spec §54: everything on except the airflow estimate.
    public var isVisibleByDefault: Bool { self != .airflow }

    /// Names of the scene category entities this toggle controls. The floor goes with the walls
    /// (it is part of the room shell) and openings with doors (both are ways through a wall).
    public var sceneCategories: [String] {
        switch self {
        case .walls: return ["walls", "floor"]
        case .doors: return ["doors", "openings"]
        case .windows: return ["windows"]
        case .furniture: return ["furniture"]
        case .chairs: return ["chairs"]
        case .samplers: return ["samplers"]
        case .hvac: return ["hvac"]
        case .airflow: return ["airflow"]
        }
    }

    /// Spec §54 has no toggle for these, so they are always shown when present.
    public static let alwaysVisibleCategories: Set<String> = ["measurements", "referencePoints"]
}

public struct ReviewLayerVisibility: Equatable, Sendable {
    private var visible: Set<ReviewLayer>

    public init() {
        visible = Set(ReviewLayer.allCases.filter(\.isVisibleByDefault))
    }

    public func isVisible(_ layer: ReviewLayer) -> Bool {
        visible.contains(layer)
    }

    public mutating func set(_ layer: ReviewLayer, visible isVisible: Bool) {
        if isVisible {
            visible.insert(layer)
        } else {
            visible.remove(layer)
        }
    }

    public func isCategoryVisible(_ category: String) -> Bool {
        if ReviewLayer.alwaysVisibleCategories.contains(category) { return true }
        guard let layer = ReviewLayer.allCases.first(where: { $0.sceneCategories.contains(category) }) else { return true }
        return isVisible(layer)
    }
}
