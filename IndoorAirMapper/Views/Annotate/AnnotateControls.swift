import IndoorAirMapperCore
import SwiftUI

/// Design D (review D, rank 10, G5 to G7): Sampler, Vent, Photo and Possible Vents, the tasks of the
/// room in reach; More holds Measure (`AnnotateToolbarPolicy.mainTools`, `moreTools`). The
/// Reference Point tool is gone; points saved before stay in the room and the export.
struct AnnotateToolbar: View {
    let model: AnnotateModel

    var body: some View {
        let state = model.toolbarState
        // Task 85: one row where it fits (the iPad). On an iPhone the tools stand in two rows,
        // so no word is cut: the three placing tools, then Possible Vents and More.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                tools(AnnotateToolbarPolicy.mainTools, state: state)
                moreMenu(state: state)
            }
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    tools(Array(AnnotateToolbarPolicy.mainTools.prefix(3)), state: state)
                }
                HStack(spacing: 12) {
                    tools(Array(AnnotateToolbarPolicy.mainTools.dropFirst(3)), state: state)
                    moreMenu(state: state)
                }
            }
        }
        .buttonStyle(.bordered)
        .labelStyle(.titleAndIcon)
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func tools(_ tools: [AnnotateTool], state: AnnotateToolbarState) -> some View {
        ForEach(tools, id: \.self) { tool in
            mainTool(tool, state: state)
        }
    }

    private func moreMenu(state: AnnotateToolbarState) -> some View {
        Menu {
            ForEach(AnnotateToolbarPolicy.moreTools, id: \.self) { tool in
                Button(title(tool), systemImage: symbol(tool)) { model.choose(tool) }
                    .disabled(!AnnotateToolbarPolicy.isEnabled(tool, state: state))
                    .accessibilityIdentifier("annotate.tool.\(tool.rawValue)")
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .disabled(state.isBusy)
        .accessibilityIdentifier("annotate.tool.more")
    }

    @ViewBuilder
    private func mainTool(_ tool: AnnotateTool, state: AnnotateToolbarState) -> some View {
        if tool == .hvac {
            Menu {
                hvacTypeButtons(model: model)
            } label: {
                Label(title(tool), systemImage: symbol(tool))
            }
            .disabled(!AnnotateToolbarPolicy.isEnabled(.hvac, state: state))
            .accessibilityIdentifier("annotate.tool.hvac")
        } else {
            Button(title(tool), systemImage: symbol(tool)) { model.choose(tool) }
                .disabled(!AnnotateToolbarPolicy.isEnabled(tool, state: state))
                .accessibilityIdentifier("annotate.tool.\(tool.rawValue)")
        }
    }

    private func title(_ tool: AnnotateTool) -> String {
        switch tool {
        case .sampler: return "Sampler"
        case .hvac: return AppWords.ventTool
        case .measure: return "Measure"
        case .photo: return "Photo"
        case .hvacCandidates: return AnnotateToolbarPolicy.ventsFoundTitle(count: model.highlightableCandidates.count)
        }
    }

    private func symbol(_ tool: AnnotateTool) -> String {
        switch tool {
        case .sampler: return "sensor"
        case .hvac: return "fan"
        case .measure: return "ruler"
        case .photo: return "camera"
        case .hvacCandidates: return "rectangle.dashed"
        }
    }
}

/// The three answers of the Vent menu (design A), used by the toolbar menu and by manual placement
/// from the candidate review.
@MainActor
func hvacTypeButtons(model: AnnotateModel) -> some View {
    ventAnswerButtons { model.chooseHVACType($0) }
}

/// The hint, the Place button, and Cancel for the tool in use.
struct AnnotateModePanel: View {
    let model: AnnotateModel

    var body: some View {
        if model.mode == .placingCO2Sensor {
            // Task 104, the guide's first version: one line, Cancel, Another Spot with two spots or more, Place Here.
            // Task 120 (audit S3): no line while the iPad's place is checked (the banner says what to do); Cancel and the
            // greyed Place Here stay.
            CO2GuidePanel(
                hint: model.hint, aimLine: model.co2PanelNote ?? model.aimLine, showsAnotherSpot: model.co2Guide?.showsAnotherSpot == true, canPlace: model.canPlace,
                onCancel: { model.cancelMode() }, onAnotherSpot: { model.anotherCO2Spot() }, onPlace: { model.place() }
            )
            // Review m9: the edge arrow stays above the panel, however tall Larger Text makes it.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { model.co2PanelTopPoints = Float($0) }
        } else if model.mode == .choosingSamplerType {
            SamplerTypeQuestionPanel(model: model)
        } else if let hint = model.hint {
            VStack(spacing: 10) {
                Text(hint)
                    .font(.headline)
                    .accessibilityIdentifier("annotate.hint")
                if let line = model.aimLine {
                    Text(line)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("annotate.aimLine")
                }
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

/// Task 147: "Which sampler is it?" before aiming, with the form's four choices. The last answer is picked out (the
/// prominent button); a tap on any of them aims with that type's hint.
struct SamplerTypeQuestionPanel: View {
    let model: AnnotateModel

    var body: some View {
        let picked = model.preselectedSamplerType
        VStack(spacing: 10) {
            Text(SamplerTypeQuestion.question)
                .font(.headline)
                .accessibilityIdentifier("annotate.samplerQuestion")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { choiceButtons(picked: picked) }
                VStack(spacing: 10) {
                    HStack(spacing: 10) { choiceButtons(picked: picked, in: 0..<2) }
                    HStack(spacing: 10) { choiceButtons(picked: picked, in: 2..<4) }
                }
            }
            Button("Cancel") { model.cancelMode() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("annotate.samplerQuestion.cancel")
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func choiceButtons(picked: SamplerTypeChoice, in range: Range<Int>? = nil) -> some View {
        let choices = SamplerTypeQuestion.choices
        ForEach(Array(choices[range ?? choices.indices]), id: \.self) { choice in
            if choice == picked {
                choiceButton(choice).buttonStyle(.borderedProminent).accessibilityAddTraits(.isSelected)
            } else {
                choiceButton(choice).buttonStyle(.bordered)
            }
        }
    }

    private func choiceButton(_ choice: SamplerTypeChoice) -> some View {
        Button(SamplerTypeQuestion.title(of: choice)) { model.chooseSamplerType(choice) }
            .accessibilityIdentifier("annotate.samplerType.\(choice.rawValue)")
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
                // Task 85: one row where it fits (the iPad); on an iPhone Move and the turns stand
                // over Edit and Delete, so no word is cut.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        if isMovable(selected) {
                            moveButtons
                            editButton
                        }
                        deleteButton
                    }
                    VStack(spacing: 10) {
                        if isMovable(selected) {
                            HStack(spacing: 10) { moveButtons }
                        }
                        HStack(spacing: 10) {
                            if isMovable(selected) { editButton }
                            deleteButton
                        }
                    }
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
                Text(ReviewScreenText.deleteMessage)
            }
        }
    }

    @ViewBuilder
    private var moveButtons: some View {
        Button("Move", systemImage: "arrow.up.and.down.and.arrow.left.and.right") { model.beginMove() }
            .accessibilityIdentifier("annotate.selection.move")
        Button("Rotate Left", systemImage: "rotate.left") { Task { await model.rotate(steps: 1) } }
            .labelStyle(.iconOnly)
            .disabled(!model.canRotateSelection)
        Button("Rotate Right", systemImage: "rotate.right") { Task { await model.rotate(steps: -1) } }
            .labelStyle(.iconOnly)
            .disabled(!model.canRotateSelection)
    }

    private var editButton: some View {
        Button("Edit", systemImage: "pencil") { model.beginEdit() }
            .accessibilityIdentifier("annotate.selection.edit")
    }

    private var deleteButton: some View {
        Button("Delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            .accessibilityIdentifier("annotate.selection.delete")
    }

    /// Move and Rotate change a stored pose; the editor supports that for samplers and vents.
    private func isMovable(_ selected: AnnotateModel.Selected) -> Bool {
        switch selected {
        case .sampler, .hvac: return true
        case .measurement, .referencePoint: return false
        }
    }

    private func title(of selected: AnnotateModel.Selected) -> String {
        Self.title(of: selected)
    }

    /// Also the name the camera's accessibility actions select a marker by (task 141).
    static func title(of selected: AnnotateModel.Selected) -> String {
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
    /// "Open Review in 3D" once the session has given up on the frame: placing on the room model in
    /// the review is the way to continue.
    let onOpenReview: () -> Void
    /// Build 75: into the scan flow, when the room's saved map may be off.
    var onScanAgain: () -> Void = {}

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
                if model.showsLightSuggestion {
                    AnnotateLightLine(text: DimLightWatch.text)
                }
                if let offer = model.savedMapOffer, ComeBackGivenUp.showsTheSavedMapLine(offersFindTheRoomAgain: model.offersFindTheRoomAgain) {
                    Text(offer.line)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("annotate.savedMapLine")
                }
                if model.frameVerifiedNow, model.sessionManager.placementBlockMessage != nil, let title = model.continueChoiceTitle {
                    Button(title) { Task { await model.continueDespiteAlignment() } }
                        .buttonStyle(.borderedProminent)
                }
                if model.offersRetryWorldFrame {
                    Button("Try Again") { Task { await model.retryWorldFrame() } }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("annotate.retryWorldFrame")
                }
                // Task 120 (audit m7): a visit that came back and gave up starts again from the saved map.
                if model.offersFindTheRoomAgain {
                    Button(ComeBackGivenUp.buttonTitle) { Task { await model.findTheRoomAfterGivingUp() } }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("annotate.findTheRoomAgain")
                }
                if presentation.showsOpenReview {
                    // Review m8 of task 120: Find the Room Again is the one prominent button when it shows.
                    if model.offersFindTheRoomAgain {
                        Button(AnnotateFramePresentation.openReviewTitle, action: onOpenReview)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("annotate.openReview")
                    } else {
                        Button(AnnotateFramePresentation.openReviewTitle, action: onOpenReview)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("annotate.openReview")
                    }
                }
                if let offer = model.savedMapOffer {
                    Button(offer.buttonTitle, action: onScanAgain)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("annotate.savedMapScan")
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

/// The confirmation after each save and what the room has. Design D (review D, G3): no standing
/// "saved automatically" line; the green line after each save says it.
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
