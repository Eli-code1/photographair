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
    @State private var enlargedPicture: HVACCandidatePicture?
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
            .sheet(item: $enlargedPicture) { picture in
                HVACCandidatePictureSheet(picture: picture)
            }
            .sheet(item: $confirmTarget) { target in
                HVACCandidateConfirmSheet(
                    row: target.row,
                    isSaving: target.review.savingCandidateID != nil,
                    errorMessage: target.review.errorMessage,
                    suggestionState: target.review.suggestionState(for: target.row.id),
                    picture: target.review.pictures[target.row.id],
                    onSave: { type, answer, direction, shown in
                        target.review.errorMessage = nil
                        Task {
                            if await target.review.confirm(target.row, type: type, airAnswer: answer, direction: direction, shownSuggestion: shown) {
                                confirmTarget = nil
                                model.didResolveHighlighted()
                            }
                        }
                    },
                    onReject: {
                        target.review.errorMessage = nil
                        Task {
                            if await target.review.reject(target.row) {
                                confirmTarget = nil
                                model.didResolveHighlighted()
                            }
                        }
                    }
                )
                .task(id: target.row.id) { await target.review.loadSuggestion(for: target.row) }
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
                HVACCandidateRoomMiniMap(model: model)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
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
        let room = RoomSceneBuilder.build(geometry: model.review.geometry, annotations: model.review.annotations, airflow: nil, openings: model.review.openings)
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
                // The picture next to the place, so both are seen together.
                if let picture = review.pictures[row.id] {
                    Button { enlargedPicture = picture } label: {
                        HVACCandidatePictureView(picture: picture, width: 88)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("hvacRoom.picture")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(HVACCandidateText.candidateTitle(row.number))
                        .font(.headline)
                        .accessibilityIdentifier("hvacRoom.highlighted")
                    // Task 56: the two lines of the row, and the reasons folded under "Why".
                    Text(row.placeAndSizeText).font(.subheadline)
                    Text(row.secondLineText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if !row.whyReasons.isEmpty {
                        HVACCandidateWhyGroup(reasons: row.whyReasons)
                            .id(row.id)
                    }
                }
                Spacer()
                if row.rejectedBefore != nil {
                    Button(HVACAnswerText.bringBack, systemImage: "arrow.uturn.backward") {
                        Task { await review.bringBack(row) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(review.savingCandidateID != nil)
                    .accessibilityIdentifier("hvacRoom.bringBackButton")
                } else {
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
                }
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

/// Task 56: the strongest reasons for and against, closed until tapped. Information only.
private struct HVACCandidateWhyGroup: View {
    let reasons: [String]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(HVACCandidateWhy.title)
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .font(.footnote)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .accessibilityLabel(HVACCandidateWhy.title)
            .accessibilityValue(isExpanded ? "open" : "closed")
            .accessibilityIdentifier("hvacRoom.why")
            if isExpanded {
                ForEach(reasons, id: \.self) { reason in
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("hvacRoom.whyReason")
            }
        }
    }
}
