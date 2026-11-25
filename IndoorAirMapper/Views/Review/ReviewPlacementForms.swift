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
    @State private var airChoice: VentAirChoice
    @State private var direction: VentDirectionForm
    @State private var notes = ""
    @State private var size: VentFormSize
    private let ventPosition: SIMD3<Float>
    private let likely: VentAirAnswer?
    /// Audit REV-7: worked out from the dial's current frame each time, so after "use what the app saw" turned the
    /// dial, the walls on it turn with it.
    private var landmarks: [VentDialLandmark] {
        VentDialLandmarks.landmarks(ventPosition: ventPosition, frame: direction.frame, geometry: model.geometry)
    }

    /// Framed by the pose the vent will be saved with, on the surface of the room model it was
    /// placed on. Design D: opens on the answer chosen in the Add a Vent menu, with the tiles and
    /// More, as the camera screen's form does.
    init(model: RoomReviewModel) {
        self.model = model
        let placement = model.placementSession?.placement
        let transform = (try? placement?.transform()) ?? .identity
        let form = VentDirectionForm.newPlacement(transform: transform, normal: placement?.normal)
        _direction = State(initialValue: form)
        _size = State(initialValue: VentFormSize(transform: transform))
        var chosen = HVACType.unknown
        if case .hvac(let type) = model.placementSession?.goal { chosen = type }
        _airChoice = State(initialValue: VentAirChoice.chosenBeforeAiming(chosen))
        likely = VentAirAnswerRule.likely(position: transform.position, normal: placement?.normal, floorY: model.geometry?.spatialContext.floorY)
        ventPosition = transform.position
    }

    /// The vent is saved turned as the app measured it, so the dial is turned with it, and its
    /// size becomes the size row's value.
    private func useSeenCandidate() {
        guard let placement = model.placementSession?.placement, let candidate = model.seenCandidate?.candidate,
              let rectangle = HVACSeenCandidateFinder.rectangle(of: candidate, at: placement.position, surfaceNormal: placement.normal) else { return }
        model.usesSeenCandidate = true
        direction = direction.reframed(transform: rectangle.transform, normal: placement.normal)
        size.setMeasured(VentMeasuredSize(widthMeters: rectangle.widthMeters, heightMeters: rectangle.heightMeters, source: .measuredByApp))
    }

    var body: some View {
        ReviewPlacementFormShell(model: model, title: AppWords.placeVentTitle, saveIdentifier: "review.place.hvac.save", canSave: true) {
            HVACPlacementFieldsSection(
                airChoice: $airChoice, likely: likely, size: $size, direction: $direction, landmarks: landmarks, notes: $notes,
                identifierPrefix: "review.place.hvac"
            )
            if let seen = model.seenCandidate {
                HVACSeenCandidateSection(
                    seen: seen, isUsed: model.usesSeenCandidate, identifierPrefix: "review.place.hvac",
                    onUse: useSeenCandidate, onDecline: { model.seenCandidate = nil }
                )
            }
        } save: {
            await model.saveNewHVAC(type: airChoice.storedType(shape: .rectangle), airAnswer: airChoice.answer, direction: direction.storedValues, notes: notes, size: size.toSave)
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
                            .plainLine()
                    }
                }
                fields()
                Section {
                    // Worked out, never typed: on the screen's background.
                    Group {
                        // Task b108: no "Facing: as suggested" line; who chose the facing stays in the saved provenance.
                        if let description = model.placementDescription {
                            Text(description)
                                .accessibilityIdentifier("review.place.form.position")
                        }
                    }
                    .plainLine()
                } header: {
                    Text("Position")
                } footer: {
                    Text(ReviewScreenText.placedOnTheModelNote)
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
