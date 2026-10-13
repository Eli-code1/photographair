import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Spec §21: the "AIR SAMPLER" form right after the raycast. Only the sampler ID is required.
struct SamplerPlacementForm: View {
    @Bindable var model: AnnotateModel
    @State private var isSaving = false
    /// Design batch E (review D, H1): no red line before Save was tapped.
    @State private var saveTapped = false

    var body: some View {
        NavigationStack {
            Form {
                FormRefusalSection(text: model.formRefusal, onAimAgain: model.aimAgain)
                if let current = model.pendingSampler {
                    let binding = Binding.pending($model.pendingSampler, current: current)
                    SamplerFieldsSection(
                        values: binding.values,
                        issues: issues(for: binding.wrappedValue.values),
                        identifierPrefix: "annotate.sampler",
                        saveTapped: saveTapped
                    )
                    PlacementQualitySection(trackingQuality: binding.wrappedValue.hit.trackingQuality)
                }
            }
            .navigationTitle("Air Sampler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.discardPending() }
                        .accessibilityIdentifier("annotate.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveTapped = true
                        // Save stays tappable; with an issue it says what is missing instead.
                        guard canSave else { return }
                        isSaving = true
                        Task {
                            if await model.saveSampler() { model.sheet = nil }
                            isSaving = false
                        }
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("annotate.sampler.save")
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func issues(for values: SamplerFormValues) -> [SamplerFormIssue] {
        SamplerFormValidator.issues(for: values, existingSamplerIDs: model.annotations.samplers.map(\.samplerID))
    }

    private var canSave: Bool {
        guard let values = model.pendingSampler?.values else { return false }
        return !isSaving && !issues(for: values).contains(where: SamplerFormValidator.isBlocking)
    }
}

/// Spec §36, §38, §41: a vent placed by hand. The size is optional and comes only from the
/// "Measure size" step; the discharge pattern is asked for supplies.
struct HVACPlacementForm: View {
    @Bindable var model: AnnotateModel
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                FormRefusalSection(text: model.formRefusal, onAimAgain: model.aimAgain)
                if let current = model.pendingHVAC {
                    let binding = Binding.pending($model.pendingHVAC, current: current)
                    let pending = binding.wrappedValue
                    HVACPlacementFieldsSection(
                        type: pending.type,
                        airChoice: binding.airChoice,
                        likely: VentAirAnswerRule.likely(
                            position: pending.placement.transform.position, normal: pending.placement.surfaceNormal,
                            floorY: model.roomFloorY
                        ),
                        direction: binding.direction,
                        notes: binding.notes,
                        identifierPrefix: "annotate.hvac",
                        footerNote: pending.placement.surfaceNormal == nil ? ManualHVACPlacement.normalNotMeasuredNote : nil
                    )
                    if let seen = pending.seen {
                        HVACSeenCandidateSection(
                            seen: seen, isUsed: pending.usesSeen, identifierPrefix: "annotate.hvac",
                            onUse: { model.pendingHVAC?.useSeen() }, onDecline: { model.pendingHVAC?.seen = nil }
                        )
                    }
                    Section {
                        if let outline = pending.outline {
                            LabeledContent("Size", value: VentOutlineTexts.size(widthMeters: outline.widthMeters, heightMeters: outline.heightMeters))
                                .accessibilityIdentifier("annotate.hvac.measuredSize")
                            if pending.outlineOrigin.sizeSource == .measuredByApp {
                                Label(VentOutlineTexts.measuredNote, systemImage: "ruler")
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("annotate.hvac.sizeMeasured")
                            } else {
                                // Task 47: an offered outline, or one whose corners were dragged
                                // (review A, I3), was pulled into shape by the user, not measured.
                                Text(VentOutlineTexts.setByYouNote)
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("annotate.hvac.sizeSetByYou")
                            }
                        } else if let rectangle = pending.rectangle {
                            LabeledContent("Width", value: LocalizedNumberParser.formatMeters(rectangle.widthMeters))
                            LabeledContent("Height", value: LocalizedNumberParser.formatMeters(rectangle.heightMeters))
                        } else {
                            if pending.outlineNotFound {
                                Text(VentOutlineTexts.notFoundMessage)
                                    .accessibilityIdentifier("annotate.hvac.outlineNotFound")
                            }
                            VentSizeFields(size: binding.enteredSize, identifierPrefix: "annotate.hvac")
                        }
                    } header: {
                        Text("Size")
                    } footer: {
                        if pending.usesSeen {
                            Text("Measured by the app when it saw this vent. You can correct the values later in Edit.")
                        }
                    }
                    Section {
                        DisclosureGroup("Details") {
                            Button(VentOutlineTexts.measureByCornersTitle) { model.beginVentSizeMeasurement() }
                                .disabled(pending.placement.surfaceNormal == nil)
                                .accessibilityIdentifier("annotate.hvac.measureByCorners")
                            if pending.placement.surfaceNormal == nil {
                                Text("The size cannot be measured without the surface direction.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    PlacementQualitySection(trackingQuality: pending.trackingQuality)
                }
            }
            .navigationTitle(AppWords.ventFormTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.discardPending() }
                        .accessibilityIdentifier("annotate.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        isSaving = true
                        Task {
                            if await model.saveHVAC() { model.sheet = nil }
                            isSaving = false
                        }
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("annotate.hvac.save")
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

struct ReferencePointForm: View {
    @Bindable var model: AnnotateModel
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                FormRefusalSection(text: model.formRefusal, onAimAgain: model.aimAgain)
                if let current = model.pendingReferencePoint {
                    let binding = Binding.pending($model.pendingReferencePoint, current: current)
                    ReferencePointFieldsSection(label: binding.label, identifierPrefix: "annotate.referencePoint")
                    PlacementQualitySection(trackingQuality: binding.wrappedValue.hit.trackingQuality)
                }
            }
            .navigationTitle("Reference Point")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.discardPending() }
                        .accessibilityIdentifier("annotate.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        isSaving = true
                        Task {
                            if await model.saveReferencePoint() { model.sheet = nil }
                            isSaving = false
                        }
                    }
                    .disabled(isSaving || (model.pendingReferencePoint?.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true))
                    .accessibilityIdentifier("annotate.referencePoint.save")
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

/// Spec §46: category and an optional note for the photo that was just taken.
struct PhotoForm: View {
    @Bindable var model: AnnotateModel
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                if let current = model.pendingPhoto {
                    let binding = Binding.pending($model.pendingPhoto, current: current)
                    // Design batch E (review D, H11): the photo itself, so the person sees what he saves.
                    if let image = UIImage(data: current.photo.data) {
                        Section {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 360)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .accessibilityLabel("The photo")
                                .accessibilityIdentifier("annotate.photo.picture")
                        }
                    }
                    Section {
                        Picker("Category", selection: binding.category) {
                            ForEach(PhotoCategoryChoices.all, id: \.self) { Text(PhotoCategoryChoices.displayName($0)).tag($0) }
                        }
                        TextField("Note", text: binding.note, axis: .vertical)
                            .accessibilityIdentifier("annotate.photo.note")
                            .lineLimit(2...6)
                    } footer: {
                        // H11: no footer when the position is saved; the one line only when it is not.
                        if !model.photoPoseWillBeStored {
                            Text("The camera position is not saved with this photo, because the iPad's position in the room was not certain.")
                                .accessibilityIdentifier("annotate.photo.poseNote")
                        }
                    }
                }
            }
            .navigationTitle("Room Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Discard") { model.discardPending() }
                        .accessibilityIdentifier("annotate.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        isSaving = true
                        Task {
                            if await model.savePhoto() { model.sheet = nil }
                            isSaving = false
                        }
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("annotate.photo.save")
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

/// Tells the user when the position was found while the iPad was unsure of it (rule 6). The
/// stored provenance still says `limited`; the screen uses plain words.
private struct PlacementQualitySection: View {
    let trackingQuality: TrackingQuality

    var body: some View {
        if trackingQuality != .normal {
            Section {
                // What the user should know before he saves: a calm line, no color (task 39).
                Text(AnnotateMarkingTexts.uncertainPositionNote)
            }
        }
    }
}

/// A save refused while this form is open (the frame was lost after aiming, or placing is
/// locked). Shown inside the form, because an alert of the screen below cannot appear while it
/// presents this sheet. What was typed stays, and Save stays available.
private struct FormRefusalSection: View {
    let text: String?
    let onAimAgain: () -> Void

    var body: some View {
        if let text {
            Section {
                Text(text)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("annotate.form.refusal")
                Button(AnnotateMarkingTexts.aimAgainTitle, action: onAimAgain)
                    .accessibilityIdentifier("annotate.form.aimAgain")
            }
        }
    }
}
