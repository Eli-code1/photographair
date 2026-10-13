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

    /// A size set with the sliders or a common size. What the app saw (task 36) is taken in
    /// `saveNewHVAC` instead when the person chose it.
    private var sizeToSave: (width: Double, height: Double, source: VentSizeSource)? {
        guard size.isKnown else { return nil }
        return (LengthSliderScale.meters(fromCentimeters: size.centimeters(.width)), LengthSliderScale.meters(fromCentimeters: size.centimeters(.height)), .userEntered)
    }

    private var type: HVACType {
        if case .hvac(let type) = model.placementSession?.goal { return type }
        return .unknown
    }

    /// The vent is saved turned as the app measured it, so the dial is turned with it.
    private func useSeenCandidate() {
        guard let placement = model.placementSession?.placement, let candidate = model.seenCandidate?.candidate,
              let rectangle = HVACSeenCandidateFinder.rectangle(of: candidate, at: placement.position, surfaceNormal: placement.normal) else { return }
        model.usesSeenCandidate = true
        direction = direction.reframed(transform: rectangle.transform, normal: placement.normal)
    }

    var body: some View {
        ReviewPlacementFormShell(model: model, title: AppWords.placeVentTitle, saveIdentifier: "review.place.hvac.save", canSave: true) {
            HVACPlacementFieldsSection(type: type, direction: $direction, landmarks: landmarks, notes: $notes, identifierPrefix: "review.place.hvac")
            if let seen = model.seenCandidate {
                HVACSeenCandidateSection(
                    seen: seen, isUsed: model.usesSeenCandidate, identifierPrefix: "review.place.hvac",
                    onUse: useSeenCandidate, onDecline: { model.seenCandidate = nil }
                )
            }
            Section {
                if model.usesSeenCandidate, let candidate = model.seenCandidate?.candidate {
                    LabeledContent("Width", value: LocalizedNumberParser.formatMeters(Double(candidate.widthMeters)))
                    LabeledContent("Height", value: LocalizedNumberParser.formatMeters(Double(candidate.heightMeters)))
                    Text("Measured by the app when it saw this vent. You can correct the values later in Edit.")
                        .foregroundStyle(.secondary)
                } else {
                    // Task 37: without what the app saw, the common sizes and the sliders.
                    VentSizeFields(size: $size, identifierPrefix: "review.place.hvac")
                }
            } header: {
                Text("Size")
            }
        } save: {
            await model.saveNewHVAC(direction: direction.storedValues, notes: notes, size: sizeToSave)
        }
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
