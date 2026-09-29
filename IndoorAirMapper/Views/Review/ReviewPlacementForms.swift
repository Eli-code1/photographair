import SwiftUI
import IndoorAirMapperCore

/// The form "Place Here" opens for a new annotation. It asks what the AR screen's form asks, with
/// the same field sections; the position is shown, never typed (intake height is derived).
struct ReviewPlacementFormSheet: View {
    let model: RoomReviewModel
    let form: ReviewPlacementForm

    var body: some View {
        switch form {
        case .sampler: ReviewSamplerPlacementForm(model: model)
        case .hvac: ReviewHVACPlacementForm(model: model)
        case .referencePoint: ReviewReferencePointPlacementForm(model: model)
        }
    }
}

private struct ReviewSamplerPlacementForm: View {
    let model: RoomReviewModel
    @State private var values: SamplerFormValues

    /// Starts on the type chosen before the tap, so the ghost and the form agree.
    init(model: RoomReviewModel) {
        self.model = model
        var initial = SamplerFormValues.newPlacement()
        if case .sampler(let type) = model.placementSession?.goal { initial.samplerType = type }
        _values = State(initialValue: initial)
    }

    private var issues: [SamplerFormIssue] {
        SamplerFormValidator.issues(for: values, existingSamplerIDs: model.annotations.samplers.map(\.samplerID))
    }

    var body: some View {
        ReviewPlacementFormShell(model: model, title: "Air Sampler", saveIdentifier: "review.place.sampler.save", canSave: !issues.contains(where: SamplerFormValidator.isBlocking)) {
            SamplerFieldsSection(values: $values, issues: issues, identifierPrefix: "review.place.sampler")
                // A different type stands at a different intake height, so the position follows.
                .onChange(of: values.samplerType) { _, type in model.setPlacementSamplerType(type) }
        } save: {
            await model.saveNewSampler(values: values)
        }
    }
}

private struct ReviewHVACPlacementForm: View {
    let model: RoomReviewModel
    @State private var direction: VentDirectionForm
    @State private var notes = ""
    @State private var seen: HVACCandidate?
    @State private var usesSeenSize = true
    @State private var size: VentSizeForm
    private let landmarks: [VentDialLandmark]
    private let position: SIMD3<Float>

    /// Framed by the pose the vent will be saved with, on the surface of the room model it was placed on.
    init(model: RoomReviewModel) {
        self.model = model
        let placement = model.placementSession?.placement
        let transform = (try? placement?.transform()) ?? .identity
        let form = VentDirectionForm.newPlacement(transform: transform, normal: placement?.normal)
        _direction = State(initialValue: form)
        _size = State(initialValue: VentSizeForm.unmeasured(type: .unknown, transform: transform))
        position = transform.position
        landmarks = VentDialLandmarks.landmarks(ventPosition: transform.position, frame: form.frame, geometry: model.geometry)
    }

    /// The size of what the app saw here first, otherwise the common sizes and the sliders.
    private var sizeToSave: (width: Double, height: Double, source: VentSizeSource)? {
        if let seen, usesSeenSize { return (Double(seen.widthMeters), Double(seen.heightMeters), .measuredByApp) }
        guard size.isKnown else { return nil }
        return (LengthSliderScale.meters(fromCentimeters: size.centimeters(.width)), LengthSliderScale.meters(fromCentimeters: size.centimeters(.height)), .userEntered)
    }

    private var type: HVACType {
        if case .hvac(let type) = model.placementSession?.goal { return type }
        return .unknown
    }

    var body: some View {
        ReviewPlacementFormShell(model: model, title: "Place HVAC Feature", saveIdentifier: "review.place.hvac.save", canSave: true) {
            HVACPlacementFieldsSection(type: type, direction: $direction, landmarks: landmarks, notes: $notes, identifierPrefix: "review.place.hvac")
            Section {
                if let seen, usesSeenSize {
                    LabeledContent("Size", value: VentOutlineTexts.size(widthMeters: Double(seen.widthMeters), heightMeters: Double(seen.heightMeters)))
                        .accessibilityIdentifier("review.place.hvac.seenSize")
                    Label("Measured by the app when it saw this vent.", systemImage: "ruler")
                        .foregroundStyle(.secondary)
                    Button(VentOutlineTexts.setSizeMyselfTitle) { usesSeenSize = false }
                } else {
                    VentSizeFields(size: $size, identifierPrefix: "review.place.hvac")
                }
            } header: {
                Text("Size")
            }
        } save: {
            await model.saveNewHVAC(direction: direction.storedValues, notes: notes, size: sizeToSave)
        }
        .task { seen = await model.candidateNear(position) }
    }
}

private struct ReviewReferencePointPlacementForm: View {
    let model: RoomReviewModel
    @State private var label = ""

    var body: some View {
        ReviewPlacementFormShell(model: model, title: "Reference Point", saveIdentifier: "review.place.referencePoint.save", canSave: !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            ReferencePointFieldsSection(label: $label, identifierPrefix: "review.place.referencePoint")
        } save: {
            await model.saveNewReferencePoint(label: label)
        }
    }
}

/// Navigation bar with Cancel and Save, and the derived position below the fields. Cancel removes
/// the ghost too; a failed save keeps both so the person can try again.
private struct ReviewPlacementFormShell<Fields: View>: View {
    let model: RoomReviewModel
    let title: String
    let saveIdentifier: String
    let canSave: Bool
    @ViewBuilder let fields: () -> Fields
    let save: () async -> Bool

    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                // Shown here, not as the review's alert, which cannot appear over this sheet.
                if let errorMessage = model.errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("review.place.form.error")
                    }
                }
                fields()
                Section {
                    if let description = model.placementDescription {
                        Text(description)
                            .accessibilityIdentifier("review.place.form.position")
                    }
                    if let facing = model.suggestedFacingFormText {
                        Text(facing)
                            .accessibilityIdentifier("review.place.form.facing")
                    }
                } header: {
                    Text("Position")
                } footer: {
                    Text("Placed on the room model. The height comes from the model and is not typed.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancelPlacement() }
                        // The form's own flag as well: it is set in the same tap as Save.
                        .disabled(isSaving || model.isSavingPlacement)
                        .accessibilityIdentifier("review.place.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.errorMessage = nil
                        isSaving = true
                        Task {
                            _ = await save()
                            isSaving = false
                        }
                    }
                    .disabled(!canSave || isSaving)
                    .accessibilityIdentifier(saveIdentifier)
                }
            }
        }
        .interactiveDismissDisabled()
    }
}
