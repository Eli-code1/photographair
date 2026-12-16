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
    /// The best spot stands out; the others are fainter but still clearly a sampler. Design batch C
    /// (review D, J29): drawn stronger than before (0.8 and 0.5), since the shots report found them
    /// nearly invisible.
    private static let bestOpacity: Float = 0.9
    private static let otherOpacity: Float = 0.7
    private static let intakeRadiusMeters: Float = 0.03
    /// Every spot has a ring on the surface below it; the best spot's is much thicker, so it is
    /// told apart by shape, not by color alone.
    private static let bestRing: (inner: Float, outer: Float) = (0.16, 0.36)
    private static let otherRing: (inner: Float, outer: Float) = (0.25, 0.28)
    private static let signaturePrefix = "suggestionGhosts.built:"

    static func make() -> Entity {
        let root = Entity()
        root.name = name
        return root
    }

    static func update(_ root: Entity, model: RoomReviewModel) {
        defer {
            let camera = model.camera.transformMatrix
            SamplerFacingArrow.orientWords(in: root, cameraRotation: simd_quatf(camera))
        }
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
        for (index, suggestion) in suggestions.enumerated() where suggestion.id != hiddenID {
            root.addChild(ghost(for: suggestion, isBest: index == 0, samplerType: samplerType, selected: suggestion.id == selectedID, geometry: geometry))
        }
    }

    private static func ghost(for suggestion: PlacementGuidanceSuggestion, isBest: Bool, samplerType: String?, selected: Bool, geometry: RoomGeometry?) -> Entity {
        let intake = suggestion.intakePosition.simd
        let entity = Entity()
        entity.position = intake
        let opacity = isBest ? bestOpacity : otherOpacity
        // Turned to the suggested facing (world upright, front along local +Z), with its arrow.
        let facingRig = Entity()
        if let yaw = suggestion.facingYawRadians, yaw.isFinite {
            facingRig.orientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        }
        entity.addChild(facingRig)
        // The sampler's own true-scale model, see-through: clearly the device, clearly not saved.
        let model: Entity
        var halfFootprint: Float = 0.1
        // A spot that needs a stand shows the device on its tripod.
        if let description = SamplerCatalog.description(for: SamplerCatalog.kind(forSamplerType: samplerType), onTripod: suggestion.needsStand) {
            model = SamplerModelFactory.makeEntity(for: description)
            model.position = -description.intakePoint
            halfFootprint = max(description.boundingSize.x, description.boundingSize.z) / 2
        } else {
            let body = SamplerMount.body(forSamplerType: samplerType)
            let size = body.size ?? SIMD3<Float>(repeating: 0.15)
            model = ModelEntity(mesh: .generateBox(size: size, cornerRadius: 0.01), materials: [RenderStyle.unlit(color)])
            model.position = body.centerOffset(for: .standing)
        }
        model.components.set(OpacityComponent(opacity: opacity))
        facingRig.addChild(model)
        entity.addChild(ModelEntity(mesh: .generateSphere(radius: intakeRadiusMeters), materials: [RenderStyle.unlit(color, opacity: 0.9)]))
        // A spot on the floor needs a stand: its pole and foot, drawn as for a saved sampler.
        var groundPoint = intake
        // The model is turned to the suggested facing (or not at all), so the pole meets its tripod thread.
        let yaw = suggestion.facingYawRadians.flatMap { $0.isFinite ? $0 : nil } ?? 0
        if suggestion.needsStand, let pole = SamplerStand.pole(intake: intake, samplerType: samplerType, surfaceNormal: SIMD3<Float>(0, 1, 0), geometry: geometry, facingYawRadians: yaw), pole.lengthMeters > 0 {
            let poleEntity = ReviewStandPole.make()
            ReviewStandPole.update(poleEntity, pole: pole, relativeTo: intake)
            poleEntity.components.set(OpacityComponent(opacity: max(opacity, 0.7)))
            entity.addChild(poleEntity)
            groundPoint = pole.bottom
        } else {
            groundPoint.y -= Float(suggestion.intakeHeightAboveFloorMeters - suggestion.baseHeightAboveFloorMeters)
        }
        let size = isBest ? bestRing : otherRing
        if let ring = SamplerModelFactory.flatRing(innerRadius: size.inner, outerRadius: size.outer) {
            let ringEntity = ModelEntity(mesh: ring, materials: [RenderStyle.unlit(color, opacity: isBest || selected ? 0.95 : 0.6)])
            ringEntity.position = groundPoint - intake + SIMD3<Float>(0, RenderStyle.aboveSurfaceMeters, 0)
            entity.addChild(ringEntity)
        }
        if suggestion.facingYawRadians != nil {
            let style = arrowStyle(isBest: isBest, selected: selected)
            let start = arrowStart(halfFootprint: halfFootprint, isBest: isBest)
            // Design batch C (J29): the arrow without the word "Front".
            facingRig.addChild(SamplerFacingArrow.make(start: start, surfaceY: groundPoint.y - intake.y, style: style, showsWord: false))
            if suggestion.needsStand {
                facingRig.addChild(SamplerFacingArrow.make(start: halfFootprint + 0.03, surfaceY: -0.02, style: .small(Self.arrowColor), showsWord: false))
            }
        }
        return entity
    }

    private static let arrowColor = UIColor(red: 0.35, green: 0.15, blue: 0.65, alpha: 1)

    private static func arrowStyle(isBest: Bool, selected: Bool) -> SamplerFacingArrow.Style {
        isBest || selected ? .filled(arrowColor) : .outlined(arrowColor)
    }

    /// In front of the ring, so the ring and the arrow never cover each other.
    private static func arrowStart(halfFootprint: Float, isBest: Bool) -> Float {
        max(halfFootprint + 0.05, (isBest ? bestRing.outer : otherRing.outer) + 0.02)
    }

    #if DEBUG
    /// UI tests only: the world point in the middle of a suggestion's floor arrow, as drawn above.
    static func arrowMiddle(for suggestion: PlacementGuidanceSuggestion, isBest: Bool, selected: Bool, samplerType: String?, geometry: RoomGeometry?) -> SIMD3<Float>? {
        guard let yaw = suggestion.facingYawRadians, yaw.isFinite else { return nil }
        let intake = suggestion.intakePosition.simd
        let halfFootprint = SamplerCatalog.description(for: SamplerCatalog.kind(forSamplerType: samplerType)).map { max($0.boundingSize.x, $0.boundingSize.z) / 2 } ?? 0.1
        var groundY = intake.y - Float(suggestion.intakeHeightAboveFloorMeters - suggestion.baseHeightAboveFloorMeters)
        if suggestion.needsStand, let pole = SamplerStand.pole(intake: intake, samplerType: samplerType, surfaceNormal: SIMD3<Float>(0, 1, 0), geometry: geometry), pole.lengthMeters > 0 {
            groundY = pole.bottom.y
        }
        let local = SamplerFacingArrow.middle(start: arrowStart(halfFootprint: halfFootprint, isBest: isBest), surfaceY: groundY - intake.y, style: arrowStyle(isBest: isBest, selected: selected))
        return intake + simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)).act(local)
    }

    /// UI tests only: eight world points round the middle of a spot's ring band (the ring isn't turned with the facing),
    /// so a test can read the ring's pixels wherever the device, its arrow and its plate leave it in view.
    static func ringPoints(for suggestion: PlacementGuidanceSuggestion, isBest: Bool, samplerType: String?, geometry: RoomGeometry?) -> [SIMD3<Float>] {
        let intake = suggestion.intakePosition.simd
        var groundY = intake.y - Float(suggestion.intakeHeightAboveFloorMeters - suggestion.baseHeightAboveFloorMeters)
        if suggestion.needsStand, let pole = SamplerStand.pole(intake: intake, samplerType: samplerType, surfaceNormal: SIMD3<Float>(0, 1, 0), geometry: geometry), pole.lengthMeters > 0 {
            groundY = pole.bottom.y
        }
        let size = isBest ? bestRing : otherRing
        let middle = (size.inner + size.outer) / 2
        let center = SIMD3<Float>(intake.x, groundY + RenderStyle.aboveSurfaceMeters, intake.z)
        return (0..<8).map { step in
            let angle = Float(step) * .pi / 4
            return center + SIMD3<Float>(cos(angle) * middle, 0, sin(angle) * middle)
        }
    }
    #endif

    private static func signature(_ suggestions: [PlacementGuidanceSuggestion], samplerType: String?, selectedID: UUID?, hiddenID: UUID?) -> String {
        ([samplerType ?? "-", selectedID?.uuidString ?? "-", hiddenID?.uuidString ?? "-"] + suggestions.map {
            "\($0.id.uuidString)@\($0.intakePosition.x),\($0.intakePosition.y),\($0.intakePosition.z),\($0.facingYawRadians.map { "\($0)" } ?? "-")"
        }).joined(separator: "|")
    }
}
