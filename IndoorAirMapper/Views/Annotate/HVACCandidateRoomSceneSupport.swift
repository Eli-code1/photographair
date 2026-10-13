import IndoorAirMapperCore
import RealityKit
import SwiftUI

// Split out of HVACCandidateRoomView.swift to keep each file to one responsibility.

/// Invisible elements at each candidate's projected center, so VoiceOver and UI tests can reach
/// the numbered outlines. They take no touches.
struct HVACCandidateRoomAccessibilityLayer: View {
    let model: HVACCandidateRoomModel
    let size: CGSize

    var body: some View {
        ZStack {
            // How many outlines the scene draws, whatever the camera shows (for VoiceOver and tests).
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel(AppWords.ventsDrawn)
                .accessibilityValue("\(model.review.rows.count)")
                .accessibilityIdentifier("hvacRoom.drawnCount")
            ForEach(model.review.rows) { row in
                if let point = model.project(row.candidate.center.simd), abs(point.x) <= 1, abs(point.y) <= 1 {
                    Color.clear
                        .frame(width: 44, height: 44)
                        .position(x: CGFloat(point.x + 1) / 2 * size.width, y: CGFloat(1 - point.y) / 2 * size.height)
                        .accessibilityElement()
                        .accessibilityLabel(HVACCandidateText.candidateTitle(row.number))
                        .accessibilityValue(row.id == model.highlightedID ? "highlighted" : "")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("hvacRoom.marker.\(row.number)")
                        .accessibilityAction { model.highlight(row.id) }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}

/// What is on screen right now, kept outside SwiftUI's diffing.
@MainActor final class HVACCandidateSceneCache {
    var builtKey = ""
    var holder: Entity?
    private var scaledGroups: [Entity] = []
    private var labels: [Entity] = []
    /// Number plate anchors of the candidate outlines with the half size of their outline.
    private var numberAnchors: [(anchor: Entity, halfExtents: SIMD2<Float>)] = []

    func collect(from root: Entity, candidates: [HVACCandidate]) {
        scaledGroups = []
        labels = []
        numberAnchors = []
        let sizes = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id.uuidString, HVACCandidateMarkerFactory.drawnHalfExtents(of: $0)) })
        var stack = [root]
        while let entity = stack.popLast() {
            if entity.name == HVACCandidateMarkerFactory.numberHeadName, let parent = entity.parent, let size = sizes[parent.name] {
                numberAnchors.append((entity, size))
            }
            if entity.name == AnnotationMarkerFactory.screenScaledName { scaledGroups.append(entity) }
            if entity.name == AnnotationMarkerFactory.labelName {
                entity.components.remove(BillboardComponent.self)
                labels.append(entity)
            }
            stack.append(contentsOf: entity.children)
        }
    }

    /// Numbers and labels keep a readable size and face the screen, as in the 3D review.
    func applyScreenSizing(cameraTransform: Transform, viewportHeight: Float) {
        for group in scaledGroups {
            let distance = simd_distance(cameraTransform.translation, group.position(relativeTo: nil))
            let scale = ReviewMarkerScale.scale(distanceMeters: distance, viewportHeightPoints: viewportHeight, verticalFOVRadians: HVACCandidateRoomModel.verticalFOVRadians)
            group.scale = SIMD3<Float>(repeating: scale)
        }
        for label in labels {
            label.setOrientation(cameraTransform.rotation, relativeTo: nil)
        }
        // The plate goes beside the outline toward the top of the screen: the camera's up
        // direction, taken into the outline's plane. Its gap grows with the plate's screen scale.
        let cameraUp = cameraTransform.rotation.act(SIMD3<Float>(0, 1, 0))
        for (anchor, halfExtents) in numberAnchors {
            guard let root = anchor.parent else { continue }
            let localUp = root.convert(direction: cameraUp, from: nil)
            let scale = anchor.children.first?.scale.x ?? 1
            let position = HVACCandidateMarkerFactory.numberPosition(
                halfWidth: halfExtents.x,
                halfHeight: halfExtents.y,
                up: SIMD2(localUp.x, localUp.y),
                gap: HVACCandidateMarkerFactory.numberGapMeters * max(1, scale)
            )
            anchor.position = SIMD3(position.x, position.y, anchor.position.z)
        }
    }
}
