import IndoorAirMapperCore
import RealityKit
import SwiftUI

/// Presents the confirm sheet for one row. The sheet reads only what this item carries, never
/// optional state of the presenting view, which can be cleared while the sheet is still on screen.
struct HVACCandidateConfirmTarget: Identifiable {
    let row: HVACCandidateRow
    let review: HVACCandidateReviewModel
    var id: UUID { row.id }
}

/// Presents "Show in Room" for one candidate. Same rule as `HVACCandidateConfirmTarget`.
struct HVACCandidateRoomTarget: Identifiable {
    let candidateID: UUID
    let review: HVACCandidateReviewModel
    var id: UUID { candidateID }
}

/// "Show in Room": the saved room model with every listed candidate as a numbered outline, the
/// chosen one highlighted and in view, with Confirm and Reject for it (Task 18). The room is built
/// by `RoomSceneBuilder`, the camera is `OrbitCamera` framed with `ReviewCameraFraming` and
/// `HVACCandidateSceneFraming`, and every touch goes to the shared `CameraGestureHost`.
struct HVACCandidateRoomView: View {
    @State private var model: HVACCandidateRoomModel
    @State private var cache = HVACCandidateSceneCache()
    @State private var confirmTarget: HVACCandidateConfirmTarget?
    @Environment(\.dismiss) private var dismiss

    private static let cameraName = "candidateRoomCamera"
    private static let holderName = "candidateRoomHolder"
    private static let orbitSensitivity: Float = 0.008
    private static let panSensitivity: Float = 0.0016

    init(target: HVACCandidateRoomTarget) {
        _model = State(initialValue: HVACCandidateRoomModel(review: target.review, highlightedID: target.candidateID))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.review.geometry == nil {
                    Text(HVACCandidateText.noRoomModel)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
                scene
                decisionBar
            }
            .navigationTitle(HVACCandidateText.roomViewTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("hvacRoom.closeButton")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Frame", systemImage: "scope") { model.frameHighlighted() }
                        .accessibilityIdentifier("hvacRoom.frameButton")
                }
            }
            .sheet(item: $confirmTarget) { target in
                HVACCandidateConfirmSheet(row: target.row, isSaving: target.review.savingCandidateID != nil, errorMessage: target.review.errorMessage) { type, pattern in
                    target.review.errorMessage = nil
                    Task {
                        if await target.review.confirm(target.row, type: type, dischargePattern: pattern) {
                            confirmTarget = nil
                            model.didResolveHighlighted()
                        }
                    }
                }
            }
        }
    }

    private var scene: some View {
        GeometryReader { geometry in
            ZStack {
                realityView
                CameraGestureHost(
                    accessibilityIdentifier: "hvacRoom.scene",
                    accessibilityLabel: "3D room model with HVAC candidates",
                    cameraDescription: model.cameraDescription,
                    onOrbit: { delta in
                        model.orbit(deltaAzimuth: -Float(delta.x) * Self.orbitSensitivity, deltaElevation: Float(delta.y) * Self.orbitSensitivity)
                    },
                    onPan: { delta in
                        let scale = model.camera.distance * Self.panSensitivity
                        model.pan(deltaRight: -Float(delta.x) * scale, deltaUp: Float(delta.y) * scale)
                    },
                    onPinch: { scale in
                        guard scale > 0 else { return }
                        model.zoom(scale: Float(1 / scale))
                    },
                    onTap: { point, size in selectCandidate(at: point, in: size) }
                )
                HVACCandidateRoomAccessibilityLayer(model: model, size: geometry.size)
            }
            .onAppear { model.updateViewport(geometry.size) }
            .onChange(of: geometry.size) { _, size in model.updateViewport(size) }
        }
    }

    private var realityView: some View {
        RealityView { content in
            content.camera = .virtual
            let camera = PerspectiveCamera()
            camera.name = Self.cameraName
            camera.camera.fieldOfViewOrientation = .vertical
            camera.camera.fieldOfViewInDegrees = HVACCandidateRoomModel.verticalFOVDegrees
            content.add(camera)
            let light = DirectionalLight()
            light.light.intensity = 2500
            light.look(at: .zero, from: SIMD3<Float>(3, 8, 5), relativeTo: nil)
            content.add(light)
            let holder = Entity()
            holder.name = Self.holderName
            content.add(holder)
            cache.holder = holder
        } update: { content in
            let cameraTransform = Transform(matrix: model.camera.transformMatrix)
            content.entities.first { $0.name == Self.cameraName }?.transform = cameraTransform
            guard let holder = content.entities.first(where: { $0.name == Self.holderName }) else { return }
            if cache.builtKey != model.sceneKey {
                rebuild(into: holder)
                cache.builtKey = model.sceneKey
            }
            cache.applyScreenSizing(cameraTransform: cameraTransform, viewportHeight: Float(model.viewportSize.height))
        }
        .background(Color(white: 0.93))
    }

    private func rebuild(into holder: Entity) {
        holder.children.removeAll()
        // Airflow is left out: this view is about where the candidates are.
        let room = RoomSceneBuilder.build(geometry: model.review.geometry, annotations: model.review.annotations, airflow: nil)
        holder.addChild(room)
        let candidates = Entity()
        candidates.name = "hvacCandidates"
        for row in model.review.rows {
            candidates.addChild(HVACCandidateMarkerFactory.outline(for: row.candidate, number: row.number, highlighted: row.id == model.highlightedID))
        }
        holder.addChild(candidates)
        cache.collect(from: holder, candidates: model.review.rows.map(\.candidate))
    }

    private func selectCandidate(at point: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0, let scene = cache.holder?.scene else { return }
        let normalized = SIMD2<Float>(Float(point.x / size.width) * 2 - 1, 1 - Float(point.y / size.height) * 2)
        let ray = model.ray(throughNormalized: normalized)
        let hits = scene.raycast(origin: ray.origin, direction: ray.direction, length: 200, query: .all, mask: .all, relativeTo: nil)
        let ids = Set(model.review.rows.map(\.id))
        if let id = hits.lazy.compactMap({ HVACCandidateMarkerFactory.candidateID(of: $0.entity, among: ids) }).first {
            model.highlight(id)
        }
    }

    @ViewBuilder
    private var decisionBar: some View {
        let review = model.review
        HStack(spacing: 12) {
            if let row = model.highlightedRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(HVACCandidateText.candidateTitle(row.number))
                        .font(.headline)
                        .accessibilityIdentifier("hvacRoom.highlighted")
                    Text([row.contextText, row.heightText, row.sizeText].compactMap { $0 }.joined(separator: " · ")).font(.subheadline)
                    Text(row.note.map { "\(row.confidenceText) · \($0)" } ?? row.confidenceText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Confirm") { confirmTarget = HVACCandidateConfirmTarget(row: row, review: review) }
                    .buttonStyle(.borderedProminent)
                    .disabled(review.confirmIsBlocked || review.savingCandidateID != nil)
                    .accessibilityIdentifier("hvacRoom.confirmButton")
                Button("Reject", role: .destructive) {
                    Task {
                        await review.reject(row)
                        if review.errorMessage == nil { model.didResolveHighlighted() }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(review.savingCandidateID != nil)
                .accessibilityIdentifier("hvacRoom.rejectButton")
            } else {
                Text("Tap a numbered outline to choose a candidate.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("hvacRoom.noSelection")
                Spacer()
            }
        }
        .padding()
        .background(.bar)
        .overlay(alignment: .top) {
            // Errors of a decision taken here; the review screen's alert is hidden behind this view.
            if let message = review.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
                    .offset(y: -40)
                    .accessibilityIdentifier("hvacRoom.error")
            }
        }
    }
}

/// Invisible elements at each candidate's projected center, so VoiceOver and UI tests can reach
/// the numbered outlines. They take no touches.
private struct HVACCandidateRoomAccessibilityLayer: View {
    let model: HVACCandidateRoomModel
    let size: CGSize

    var body: some View {
        ZStack {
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
