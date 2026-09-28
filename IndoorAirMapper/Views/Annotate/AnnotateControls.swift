import IndoorAirMapperCore
import SwiftUI

/// Spec §19: `[ Sampler ] [ HVAC ] [ Measure ] [ Photo ]` plus More (Reference Point, HVAC Candidates).
struct AnnotateToolbar: View {
    let model: AnnotateModel

    var body: some View {
        let state = model.toolbarState
        HStack(spacing: 12) {
            toolButton("Sampler", systemImage: "sensor", tool: .sampler, state: state)
            Menu {
                hvacTypeButtons(model: model)
            } label: {
                Label("HVAC", systemImage: "fan")
            }
            .disabled(!AnnotateToolbarPolicy.isEnabled(.hvac, state: state))
            .accessibilityIdentifier("annotate.tool.hvac")
            toolButton("Measure", systemImage: "ruler", tool: .measure, state: state)
            toolButton("Photo", systemImage: "camera", tool: .photo, state: state)
            Menu {
                Button("Reference Point", systemImage: "mappin") { model.choose(.referencePoint) }
                    .disabled(!AnnotateToolbarPolicy.isEnabled(.referencePoint, state: state))
                Button("HVAC Candidates", systemImage: "rectangle.dashed") { model.choose(.hvacCandidates) }
                    .disabled(!AnnotateToolbarPolicy.isEnabled(.hvacCandidates, state: state))
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .disabled(state.isBusy)
            .accessibilityIdentifier("annotate.tool.more")
        }
        .buttonStyle(.bordered)
        .labelStyle(.titleAndIcon)
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func toolButton(_ title: String, systemImage: String, tool: AnnotateTool, state: AnnotateToolbarState) -> some View {
        Button(title, systemImage: systemImage) { model.choose(tool) }
            .disabled(!AnnotateToolbarPolicy.isEnabled(tool, state: state))
            .accessibilityIdentifier("annotate.tool.\(tool.rawValue)")
    }
}

/// The four HVAC choices of spec §36, used by the toolbar menu and by manual placement from the
/// candidate review.
@ViewBuilder
func hvacTypeButtons(model: AnnotateModel) -> some View {
    ForEach(HVACType.allCases, id: \.self) { type in
        Button(type == .unknown ? "Unknown HVAC" : ReviewInspectorFormatter.title(for: type)) { model.chooseHVACType(type) }
    }
}

/// The hint, the Place button, and Cancel for the tool in use.
struct AnnotateModePanel: View {
    let model: AnnotateModel

    var body: some View {
        if let hint = model.hint {
            VStack(spacing: 10) {
                Text(hint)
                    .font(.headline)
                    .accessibilityIdentifier("annotate.hint")
                HStack(spacing: 12) {
                    Button("Cancel") { model.cancelMode() }
                        .buttonStyle(.bordered)
                    if case .measuring = model.mode, model.measurement.canSave {
                        Button("Discard") { model.measurement.discard() }
                            .buttonStyle(.bordered)
                        Button("Save") { Task { await model.saveMeasurement() } }
                            .accessibilityIdentifier("annotate.measure.save")
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.canPlace)
                    } else if let title = model.placeButtonTitle {
                        Button(title) { model.place() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.canPlace)
                            .accessibilityIdentifier("annotate.place")
                    }
                }
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// Spec §25: Move, Rotate, Edit, Delete for the tapped marker.
struct AnnotateSelectionPanel: View {
    let model: AnnotateModel
    @State private var isConfirmingDelete = false

    var body: some View {
        if let selected = model.selected {
            VStack(spacing: 10) {
                HStack {
                    Text(title(of: selected)).font(.headline)
                    Spacer()
                    Button("Done") { model.select(annotationID: nil) }
                }
                HStack(spacing: 10) {
                    if isMovable(selected) {
                        Button("Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right") { model.beginMove() }
                            .accessibilityIdentifier("annotate.selection.move")
                        Button("Rotate Left", systemImage: "rotate.left") { Task { await model.rotate(steps: 1) } }
                            .labelStyle(.iconOnly)
                            .disabled(!model.canRotateSelection)
                        Button("Rotate Right", systemImage: "rotate.right") { Task { await model.rotate(steps: -1) } }
                            .labelStyle(.iconOnly)
                            .disabled(!model.canRotateSelection)
                        Button("Edit", systemImage: "pencil") { model.beginEdit() }
                        .accessibilityIdentifier("annotate.selection.edit")
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                        .accessibilityIdentifier("annotate.selection.delete")
                }
                .buttonStyle(.bordered)
                .disabled(model.isSaving)
            }
            .padding(14)
            .frame(maxWidth: 520)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .confirmationDialog("Delete \(title(of: selected))?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await model.deleteSelected() } }
                    .accessibilityIdentifier("annotate.selection.confirmDelete")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes it from the saved room. It cannot be undone.")
            }
        }
    }

    /// Move and Rotate change a stored pose; the editor supports that for samplers and vents.
    private func isMovable(_ selected: AnnotateModel.Selected) -> Bool {
        switch selected {
        case .sampler, .hvac: return true
        case .measurement, .referencePoint: return false
        }
    }

    private func title(of selected: AnnotateModel.Selected) -> String {
        switch selected {
        case .sampler(let sampler): return "Sampler \(sampler.samplerID)"
        case .hvac(let hvac): return "\(ReviewInspectorFormatter.title(for: hvac.type)) vent"
        case .measurement(let measurement): return MeasurementText.distance(measurement.distanceMeters)
        case .referencePoint(let point): return "Reference point \(point.label)"
        }
    }
}

/// Everything that stops or limits placing, with the session manager's own texts.
struct AnnotateStatusBanner: View {
    let model: AnnotateModel
    /// "Open 3D Review" once the session has given up on the frame: placing on the room model in
    /// the review is the way to continue.
    let onOpenReview: () -> Void

    var body: some View {
        let presentation = model.framePresentation
        if let text = model.placementStatusMessage ?? (presentation.showsOpenReview ? AnnotateFramePresentation.useReviewNote : nil) {
            VStack(spacing: 10) {
                if presentation.showsProgress {
                    ProgressView()
                        .accessibilityIdentifier("annotate.frameProgress")
                }
                Text(text)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("annotate.status")
                if model.frameVerifiedNow, model.sessionManager.placementBlockMessage != nil, let title = model.continueChoiceTitle {
                    Button(title) { Task { await model.continueDespiteAlignment() } }
                        .buttonStyle(.borderedProminent)
                }
                if model.offersRetryWorldFrame {
                    Button("Try Again") { Task { await model.retryWorldFrame() } }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("annotate.retryWorldFrame")
                }
                if presentation.showsOpenReview {
                    Button(AnnotateFramePresentation.openReviewTitle, action: onOpenReview)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("annotate.openReview")
                }
            }
            .padding(14)
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// The "+" at the screen center that every placement raycasts from.
struct AnnotateReticle: View {
    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 34, weight: .light))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.8), radius: 2)
            .accessibilityHidden(true)
    }
}

/// Makes saving obvious: the confirmation after each save, the autosave note, and what the room has.
struct AnnotateSaveStatus: View {
    let model: AnnotateModel

    var body: some View {
        VStack(spacing: 6) {
            if let confirmation = model.savedConfirmation {
                Label(confirmation, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.green.opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    // One element with the text as its label; the checkmark image alone reads as "Selected".
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(confirmation))
                    .accessibilityIdentifier("annotate.savedConfirmation")
            }
            Text(AnnotateSaveFeedback.autosaveNote)
                .font(.footnote)
                .accessibilityIdentifier("annotate.autosaveNote")
            Text(model.countsText)
                .font(.footnote.monospacedDigit())
                .accessibilityIdentifier("annotate.counts")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .animation(.easeInOut(duration: 0.2), value: model.savedConfirmation)
    }
}
