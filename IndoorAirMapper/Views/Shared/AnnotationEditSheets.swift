import SwiftUI
import IndoorAirMapperCore

/// Edit a sampler: all metadata, and its position as a value (typed X/Y/Z only for repairs, D8). Shared by the 3D review and the
/// live AR screen, so each screen passes what the sheet needs and saves through its own model.
struct SamplerEditSheet: View {
    typealias Save = (_ values: SamplerFormValues, _ originalValues: SamplerFormValues, _ position: ReviewPositionForm) async -> Bool

    let sampler: SamplerAnnotation
    let otherSamplerIDs: [String]
    let onSave: Save
    /// Audit REV-11: why a save failed, taken from the screen under the sheet (whose alert can't show over it).
    private let takeError: () -> String?
    @State private var saveError: String?

    @Environment(\.dismiss) private var dismiss
    @State private var values: SamplerFormValues
    @State private var position: ReviewPositionForm
    @State private var isSaving = false
    private let originalValues: SamplerFormValues

    /// `roomGeometry` judges a typed position against the room (review of task 96, L10). Nil where no room model is at hand.
    init(sampler: SamplerAnnotation, otherSamplerIDs: [String], roomGeometry: RoomGeometry? = nil, takeError: @escaping () -> String? = { nil }, onSave: @escaping Save) {
        self.sampler = sampler
        self.otherSamplerIDs = otherSamplerIDs
        self.takeError = takeError
        self.onSave = onSave
        let initial = ReviewSamplerForm.values(from: sampler)
        originalValues = initial
        _values = State(initialValue: initial)
        _position = State(initialValue: ReviewPositionForm(position: sampler.transform.position, room: roomGeometry))
    }

    private var issues: [SamplerFormIssue] {
        SamplerFormValidator.issues(for: values, existingSamplerIDs: otherSamplerIDs)
    }

    private var canSave: Bool {
        !issues.contains(where: SamplerFormValidator.isBlocking) && position.issue() == nil && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                SamplerFieldsSection(values: $values, issues: issues, identifierPrefix: "review.edit")
                ReviewPositionSection(position: $position)
                EditSheetSaveError(text: saveError)
            }
            .navigationTitle("Edit Sampler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isSaving).accessibilityIdentifier("review.edit.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("review.edit.save")
                }
            }
        }
        // Cancel is the only way out without saving: a tap beside the form must not throw away what was typed.
        .interactiveDismissDisabled()
    }

    private func save() {
        isSaving = true
        Task {
            saveError = nil
            let saved = await onSave(values, originalValues, position)
            isSaving = false
            if saved { dismiss() } else { saveError = takeError() }
        }
    }
}

/// The sampler fields (Sampler ID, Type, Notes) with the validator's messages. Used by the edit
/// sheet and by the form shown right after AR placement. There is no intake height field (it is
/// derived from the 3D reconstruction, height above the floor) and no cartridge ID field (the
/// cartridge changes as people swap it, so it is not a property of the placement; owner decision).
struct SamplerFieldsSection: View {
    @Binding var values: SamplerFormValues
    let issues: [SamplerFormIssue]
    let identifierPrefix: String
    /// Design batch E (review D, H1): a missing ID is said only once Save was tapped. Forms that
    /// do not pass it say it at once, as before.
    var saveTapped = true

    /// The picker and the "Other" text are the user's input and are not derived from
    /// `values.samplerType` while typing: deriving them trimmed every keystroke ("SASS 3100"
    /// could not be typed) and flipped the picker when the text read "Apollo". The typed text is
    /// cleaned and matched to a known type only when saved (`SamplerTypeChoice.storedValue`).
    @State private var choice: SamplerTypeChoice
    @State private var otherText: String

    init(values: Binding<SamplerFormValues>, issues: [SamplerFormIssue], identifierPrefix: String, saveTapped: Bool = true) {
        _values = values
        self.issues = issues
        self.identifierPrefix = identifierPrefix
        self.saveTapped = saveTapped
        let stored = values.wrappedValue.samplerType
        let initial = SamplerTypeChoice(samplerType: stored)
        _choice = State(initialValue: initial)
        _otherText = State(initialValue: initial.otherText(from: stored))
    }

    private func apply() {
        values.samplerType = choice == .other ? otherText : choice.rawValue
    }

    var body: some View {
        Section {
            TextField("Sampler ID", text: $values.samplerID)
                .accessibilityIdentifier("\(identifierPrefix).samplerID")
            // Design batch E (review D, H2): the three types side by side, one tap.
            Picker("Type", selection: $choice) {
                ForEach(SamplerTypeChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("\(identifierPrefix).type")
            .onChange(of: choice) { apply() }
            if choice == .other {
                TextField("Sampler type", text: $otherText, prompt: Text("Type of sampler"))
                    .accessibilityIdentifier("\(identifierPrefix).otherType")
                    .onChange(of: otherText) { apply() }
            }
            TextField("Notes", text: $values.notes, axis: .vertical)
                .lineLimit(2...6)
                .accessibilityIdentifier("\(identifierPrefix).notes")
        } header: {
            Text("Air sampler")
        } footer: {
            ForEach(Array(SamplerFormValidator.shownIssues(issues, saveTapped: saveTapped).enumerated()), id: \.offset) { _, issue in
                Text(Self.message(for: issue))
                    .foregroundStyle(SamplerFormValidator.isBlocking(issue) ? .red : .orange)
            }
        }
    }

    static func message(for issue: SamplerFormIssue) -> String {
        SamplerFormValidator.message(for: issue)
    }
}

/// Edit a vent: type, size, the way the air blows for supplies (spec §41), notes, and position.
/// Shared by the 3D review and the live AR screen.
struct HVACEditSheet: View {
    typealias Save = (_ form: ReviewHVACForm, _ position: ReviewPositionForm) async -> Bool

    let hvac: HVACAnnotation
    let onSave: Save
    /// Audit REV-11: as the sampler sheet's.
    private let takeError: () -> String?
    @State private var saveError: String?

    @Environment(\.dismiss) private var dismiss
    @State private var form: ReviewHVACForm
    @State private var position: ReviewPositionForm
    @State private var isSaving = false
    private let landmarks: [VentDialLandmark]
    /// Task 66: outlined, never chosen.
    private let likely: VentAirAnswer?

    /// `roomGeometry` draws the nearest walls on the direction dial. Nil where no room model is at hand.
    init(hvac: HVACAnnotation, roomGeometry: RoomGeometry? = nil, takeError: @escaping () -> String? = { nil }, onSave: @escaping Save) {
        self.hvac = hvac
        self.takeError = takeError
        self.onSave = onSave
        let form = ReviewHVACForm(hvac: hvac, geometry: roomGeometry)
        landmarks = VentDialLandmarks.landmarks(ventPosition: hvac.transform.position, frame: form.direction.frame, geometry: roomGeometry)
        _form = State(initialValue: form)
        _position = State(initialValue: ReviewPositionForm(position: hvac.transform.position, room: roomGeometry))
        likely = VentAirAnswerRule.likely(position: hvac.transform.position, normal: hvac.surfaceNormal?.simd, floorY: roomGeometry?.spatialContext.floorY)
    }

    private var canSave: Bool {
        position.issue() == nil && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Task 66: the type as one picture question; the finer type under "More".
                    VentAirQuestion(choice: $form.airChoice, likely: likely, identifierPrefix: "review.edit", preselects: false)
                    VentTypeHelpButton()
                    if form.asksDirection {
                        VentDirectionControl(form: $form.direction, landmarks: landmarks, identifierPrefix: "review.edit")
                    }
                    VentSizeFields(size: $form.size, identifierPrefix: "review.edit")
                    TextField("Notes", text: $form.notes, axis: .vertical)
                        .lineLimit(2...6)
                } header: {
                    Text(AppWords.ventSection)
                }
                ReviewPositionSection(position: $position)
                EditSheetSaveError(text: saveError)
            }
            .navigationTitle(AppWords.editVentTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isSaving).accessibilityIdentifier("review.edit.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("review.edit.save")
                }
            }
        }
        // Cancel is the only way out without saving: a tap beside the form must not throw away what was typed.
        .interactiveDismissDisabled()
    }

    private func save() {
        isSaving = true
        Task {
            saveError = nil
            let saved = await onSave(form, position)
            isSaving = false
            if saved { dismiss() } else { saveError = takeError() }
        }
    }
}

/// The position as a value. Review D, J15: it is changed by Move on the room model; the typed X/Y/Z
/// fields come back only when Settings > Diagnostics turns on repairs (`TypedPositionRepair`). A
/// typed position is saved as "typed by hand", never as a LiDAR placement (spec §4, D8).
private struct ReviewPositionSection: View {
    @Binding var position: ReviewPositionForm
    @AppStorage(TypedPositionRepair.storageKey) private var typesPositions = TypedPositionRepair.isOnByDefault

    var body: some View {
        if typesPositions {
            Section {
                axisField("X", text: $position.xText, identifier: "review.edit.x")
                axisField("Y (height)", text: $position.yText, identifier: "review.edit.y")
                axisField("Z", text: $position.zText, identifier: "review.edit.z")
            } header: {
                Text("Position in meters")
            } footer: {
                if let issue = position.issue() {
                    Text(issue).foregroundStyle(.red)
                } else if position.isEdited {
                    Text("This position will be saved as typed by hand, not as a LiDAR placement.")
                }
            }
        } else {
            // Build 79: a read-only value beside the editable ones, so a white row without a chevron.
            Section {
                LabeledContent("Position", value: position.parsedPosition().map { ReviewInspectorFormatter.position($0) } ?? ReviewInspectorFormatter.notAvailable)
                    .accessibilityIdentifier("review.edit.position")
            } footer: {
                Text(TypedPositionRepair.movesOnTheModel)
            }
        }
    }

    private func axisField(_ label: String, text: Binding<String>, identifier: String) -> some View {
        LabeledContent(label) {
            TextField(label, text: text)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// Audit REV-11: the reason a save failed, shown in the sheet itself.
private struct EditSheetSaveError: View {
    let text: String?

    var body: some View {
        if let text {
            Section {
                Text(text).foregroundStyle(.red).accessibilityIdentifier("review.edit.error")
            }
        }
    }
}
