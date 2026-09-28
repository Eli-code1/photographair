import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Pale, see-through samplers at the suggested spots. They look unlike both a saved sampler
/// (solid orange) and the placement ghost (blue), so nobody takes them for either. Like the
/// placement ghost they have no collision shape and are not part of the room scene; their labels
/// are drawn as SwiftUI plates over the view (`ReviewSuggestionPlates`).
@MainActor
enum ReviewSuggestionGhosts {
    static let name = "suggestionGhosts"
    /// Also the edge of the plates over the ghosts, so both read as the same thing.
    static let color = UIColor(red: 0.55, green: 0.35, blue: 0.85, alpha: 1)
    private static let bodyOpacity: Float = 0.18
    private static let selectedBodyOpacity: Float = 0.38
    private static let intakeRadiusMeters: Float = 0.035
    private static let poleRadiusMeters: Float = 0.01
    private static let signaturePrefix = "suggestionGhosts.built:"

    static func make() -> Entity {
        let root = Entity()
        root.name = name
        return root
    }

    static func update(_ root: Entity, model: RoomReviewModel) {
        let state = model.suggestionState
        update(root, suggestions: state?.result?.suggestions ?? [], samplerType: state?.samplerType, selectedID: state?.selectedID, hiddenID: model.suggestionHiddenGhostID, geometry: model.geometry)
    }

    /// Rebuilt only when what is shown changes; a handful of boxes, so rebuilding is cheap.
    static func update(_ root: Entity, suggestions: [PlacementGuidanceSuggestion], samplerType: String?, selectedID: UUID?, hiddenID: UUID?, geometry: RoomGeometry?) {
        // What the ghosts were last built from is kept as the name of an empty child, so SwiftUI's
        // update closure does not rebuild them on every camera move.
        let key = signaturePrefix + signature(suggestions, samplerType: samplerType, selectedID: selectedID, hiddenID: hiddenID)
        guard !root.children.contains(where: { $0.name == key }) else { return }
        root.children.removeAll()
        let marker = Entity()
        marker.name = key
        root.addChild(marker)
        for suggestion in suggestions where suggestion.id != hiddenID {
            root.addChild(ghost(for: suggestion, samplerType: samplerType, selected: suggestion.id == selectedID, geometry: geometry))
        }
    }

    private static func ghost(for suggestion: PlacementGuidanceSuggestion, samplerType: String?, selected: Bool, geometry: RoomGeometry?) -> Entity {
        let intake = suggestion.intakePosition.simd
        let entity = Entity()
        entity.position = intake
        let bodyMaterial = RenderStyle.unlit(color, opacity: selected ? selectedBodyOpacity : bodyOpacity)
        entity.addChild(ModelEntity(mesh: .generateSphere(radius: intakeRadiusMeters), materials: [RenderStyle.unlit(color, opacity: 0.6)]))
        let body = SamplerMount.body(forSamplerType: samplerType)
        if let size = body.size {
            let box = ModelEntity(mesh: .generateBox(size: size, cornerRadius: 0.01), materials: [bodyMaterial])
            box.position = body.centerOffset(for: .standing)
            entity.addChild(box)
        }
        // A spot on the floor needs a stand: drawn as a thin see-through pole down to the floor.
        if suggestion.needsStand, let pole = SamplerStand.pole(intake: intake, samplerType: samplerType, surfaceNormal: SIMD3<Float>(0, 1, 0), geometry: geometry), pole.lengthMeters > 0 {
            let shaft = ModelEntity(mesh: .generateCylinder(height: pole.lengthMeters, radius: poleRadiusMeters), materials: [bodyMaterial])
            shaft.position = (pole.top + pole.bottom) / 2 - intake
            entity.addChild(shaft)
            let foot = ModelEntity(mesh: .generateCylinder(height: 0.004, radius: 0.3), materials: [RenderStyle.unlit(color, opacity: bodyOpacity)])
            foot.position = pole.bottom - intake
            entity.addChild(foot)
        }
        return entity
    }

    private static func signature(_ suggestions: [PlacementGuidanceSuggestion], samplerType: String?, selectedID: UUID?, hiddenID: UUID?) -> String {
        ([samplerType ?? "-", selectedID?.uuidString ?? "-", hiddenID?.uuidString ?? "-"] + suggestions.map {
            "\($0.id.uuidString)@\($0.intakePosition.x),\($0.intakePosition.y),\($0.intakePosition.z)"
        }).joined(separator: "|")
    }
}
