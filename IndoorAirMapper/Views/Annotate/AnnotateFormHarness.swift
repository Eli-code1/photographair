#if DEBUG
// Debug builds only. `-annotateFormHarness` shows the real annotation screen (`AnnotateScreen`,
// with its real sheets, dialogs, and alerts) over a throwaway in-memory store with the demo room,
// and buttons that put the model into each pending state with FAKE raycast hits. The simulator
// cannot raycast, so without this the placement forms were never shown in any automated test,
// and a crash on Cancel and Save reached the iPad (2026-09-27).
//
// The fake hits are clearly fake and never reach a real project: the harness builds its own
// AppEnvironment over a new InMemoryProjectStore that disappears with the app.

import IndoorAirMapperCore
import SwiftUI
import simd

enum AnnotateFormHarness {
    static let launchArgument = "-annotateFormHarness"

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    /// Not a measured position: a fixed point in front of the demo room's origin.
    static func fakeHit() -> RaycastHit? {
        guard let transform = try? SpatialTransform(translation: SIMD3<Float>(1.0, 1.1, -1.5)) else { return nil }
        return RaycastHit(transform: transform, position: transform.position, normal: SIMD3<Float>(0, 1, 0), trackingQuality: .normal)
    }
}

/// Shows the harness instead of `content` when `-annotateFormHarness` was passed.
struct AnnotateFormHarnessGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if AnnotateFormHarness.isRequested {
            AnnotateFormHarnessView()
        } else {
            content()
        }
    }
}

private struct AnnotateFormHarnessView: View {
    @State private var environment = AppEnvironment(projectStore: InMemoryProjectStore(), featureFlags: .defaults, isLiDARSupported: false)
    @State private var model: AnnotateModel?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let model {
                AnnotateScreen(model: model, session: environment.arSessionManager, onClose: {}, showsCamera: false)
                HarnessControls(model: model)
            } else {
                ProgressView()
            }
        }
        .environment(environment)
        .task {
            guard model == nil, let bundle = try? await DemoClassroom.install(into: environment.projectStore) else { return }
            let created = AnnotateModel(projectID: bundle.project.id, roomID: bundle.room.id, environment: environment)
            created.debugBypassesPlacementCheck = true
            await created.prepare()
            model = created
        }
    }
}

private struct HarnessControls: View {
    let model: AnnotateModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            button("harness.samplerForm", "Sampler Form") {
                guard let hit = AnnotateFormHarness.fakeHit() else { return }
                model.pendingSampler = AnnotateModel.PendingSampler(hit: hit)
                model.sheet = .samplerForm
            }
            button("harness.hvacForm", "HVAC Form") {
                guard let hit = AnnotateFormHarness.fakeHit(), let placement = ManualHVACPlacement.make(position: hit.position, normal: SIMD3<Float>(0, -1, 0)) else { return }
                model.pendingHVAC = AnnotateModel.PendingHVAC(type: .supply, placement: placement, trackingQuality: .normal)
                model.sheet = .hvacForm
            }
            button("harness.referencePointForm", "Reference Point Form") {
                guard let hit = AnnotateFormHarness.fakeHit() else { return }
                model.pendingReferencePoint = AnnotateModel.PendingReferencePoint(hit: hit)
                model.sheet = .referencePointForm
            }
            button("harness.photoForm", "Photo Form") {
                model.pendingPhoto = AnnotateModel.PendingPhoto(photo: EncodedPhoto(data: Data("harness photo".utf8), fileExtension: "jpg"), cameraTransform: nil)
                model.sheet = .photoForm
            }
            button("harness.editSampler", "Edit Sampler") {
                model.selectedID = model.annotations.samplers.first?.id
                model.beginEdit()
            }
            button("harness.editHVAC", "Edit HVAC") {
                model.selectedID = model.annotations.hvac.first?.id
                model.beginEdit()
            }
            button("harness.selectSampler", "Select Sampler") {
                model.select(annotationID: model.annotations.samplers.first?.id)
            }
            button("harness.hvacTypes", "HVAC Types") { model.isChoosingHVACType = true }
            button("harness.candidates", "Candidates") { model.choose(.hvacCandidates) }
            button("harness.lostFrame", "Lost Frame") { model.debugWorldFrameLost = true }
            button("harness.alert", "Alert") { model.message = "Harness message" }
            Text(readout)
                .font(.caption.monospaced())
                .accessibilityIdentifier("harness.readout")
        }
        .buttonStyle(.bordered)
        .padding(.top, 60)
        .padding(.leading, 12)
    }

    private var readout: String {
        let annotations = model.annotations
        return "samplers=\(annotations.samplers.count) hvac=\(annotations.hvac.count) referencePoints=\(annotations.referencePoints.count) "
            + "photos=\(annotations.photos.count) sheet=\(model.sheet?.rawValue ?? "none") mode=\(model.mode == .idle ? "idle" : "busy") "
            + "samplerIDs=\(annotations.samplers.map(\.samplerID).joined(separator: "|")) "
            + "notes=\(annotations.samplers.compactMap(\.notes).joined(separator: "|"))|\(annotations.hvac.compactMap(\.notes).joined(separator: "|"))"
    }

    private func button(_ identifier: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).accessibilityIdentifier(identifier)
    }
}
#endif
