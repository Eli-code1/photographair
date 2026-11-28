import SwiftUI
import IndoorAirMapperCore

/// "Add" in the review's toolbar: what to place on the room model. Vent asks the three answers in a
/// submenu, as the camera screen's Vent menu does (design D); the finer type is under More in the form.
struct ReviewAddMenu: View {
    let model: RoomReviewModel

    var body: some View {
        Menu {
            Menu {
                samplerTypeButtons(identifierPrefix: "review.add.sampler") { model.beginPlacement(.sampler(type: $0)) }
            } label: {
                Label("Air Sampler", systemImage: "sensor")
            }
            .accessibilityIdentifier("review.add.sampler")
            Menu {
                ventAnswerButtons { model.beginPlacement(.hvac($0)) }
            } label: {
                Label(AppWords.ventTool, systemImage: "fan")
            }
            .accessibilityIdentifier("review.add.hvac")
        } label: {
            Label("Add", systemImage: "plus")
        }
        .disabled(!model.canPlaceOnModel)
        .accessibilityIdentifier("review.add")
    }
}

/// Drawn over the 3D view while placing: the banner with what to do and what was hit, and beside it
/// one column with the raise and lower arrows and the dial (design batch C). Moving along the floor
/// is done by dragging the ghost; orbit, pan, and zoom keep working around them.
struct ReviewPlacementOverlay: View {
    let model: RoomReviewModel
    /// False on an iPhone: there the banner sits in the panel under the 3D view
    /// (`ReviewPlacementPanel`), so it never covers the room, and only the height column stays here.
    var showsBanner = true

    var body: some View {
        if let session = model.placementSession {
            HStack(alignment: .top, spacing: 10) {
                if session.placement != nil {
                    ReviewHeightControls(model: model)
                }
                if showsBanner {
                    ReviewPlacementBanner(model: model, session: session)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }
}

/// The owner (2026-11-17): on an iPhone the banner covered much of the half-height 3D view. There
/// it takes the panel's place under the view while placing: what to do and what was hit scroll, and
/// Cancel and Place Here stay pinned at the bottom, as Place Here does under Suggested Spots.
struct ReviewPlacementPanel: View {
    let model: RoomReviewModel
    let session: ReviewPlacementSession

    var body: some View {
        ScrollView {
            ReviewPlacementDetails(model: model, session: session)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ReviewPlacementActions(model: model, session: session)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(uiColor: .systemBackground))
                .overlay(alignment: .top) { Divider() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.place.banner")
    }
}

private struct ReviewPlacementBanner: View {
    let model: RoomReviewModel
    let session: ReviewPlacementSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReviewPlacementDetails(model: model, session: session)
            ReviewPlacementActions(model: model, session: session)
        }
        .padding(12)
        .frame(maxWidth: 360, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.place.banner")
    }
}

/// What to do, the surface choice, what was hit, and Suggest a Spot: the banner's words.
private struct ReviewPlacementDetails: View {
    let model: RoomReviewModel
    let session: ReviewPlacementSession

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(RoomModelPlacementText.instruction(for: session.goal.textGoal))
                .font(.headline)
                .accessibilityIdentifier("review.place.instruction")
            if !session.surfaceChoices.isEmpty {
                ReviewPlacementSurfacePicker(model: model, session: session)
            }
            if let missMessage = session.missMessage {
                // A hint that the user acts on: a plain line, no sign and no color (task 39).
                Text(missMessage)
                    .accessibilityIdentifier("review.place.message")
            }
            if let description = model.placementDescription {
                Text(description)
                    .font(.body.weight(.semibold))
                    .accessibilityIdentifier("review.place.description")
                if let facing = model.placementFacingText {
                    Text(facing)
                        .accessibilityIdentifier("review.place.facing")
                }
                Text(RoomModelPlacementText.adjustHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                if case .hvac = session.goal, session.surface != .ceiling {
                    Text(RoomModelPlacementText.ceilingHint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                // Design batch C: only until it was seen once.
                if model.showsGestureHint {
                    Text(ReviewGestureHint.text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("review.place.gestureHint")
                }
            }
            // Task b106: said once on screen. While Suggested Spots is open its panel says it, in place of the tripod switch.
            if let placement = session.placement, !placement.canBeRaised, model.suggestionState == nil {
                Text(RoomModelPlacementText.cannotBeRaised)
                    .font(.callout)
                    .accessibilityIdentifier("review.place.noRaise")
            }
            ReviewSuggestSpotButton(model: model)
        }
        // Task 141: a tap that didn't land says so to VoiceOver too, each time (review 1, m4: it answers the person's own
        // tap, so it is new again once it went).
        .announcesStatusLine(session.missMessage, repeatsWhenBack: true)
    }
}

/// Cancel and Place Here.
private struct ReviewPlacementActions: View {
    let model: RoomReviewModel
    let session: ReviewPlacementSession

    var body: some View {
        HStack(spacing: 10) {
            Button("Cancel", role: .cancel) { model.cancelPlacement() }
                .buttonStyle(.bordered)
                .disabled(session.isSaving)
                .accessibilityIdentifier("review.place.cancel")
            // Task b80 (item 17): one Place Here on screen. While Suggested Spots shows its own under
            // the panel, that one is it (it places the ghost where it stands, as this one does).
            if !ReviewUseSpotBar.isShown(for: model) {
                Button("Place Here") { Task { await model.confirmPlacement() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.placement == nil || session.isSaving)
                    .accessibilityIdentifier("review.place.confirm")
            }
        }
        // At least 44 points high, like every control while placing.
        .controlSize(.large)
    }
}

/// Design batch C: one column, the raise arrow, the height above the floor, the lower arrow, then
/// the dial. One tap is 1 cm; holding repeats and after about a second moves 5 cm per step
/// (`NudgeHold`). An arrow is disabled at its limit (the surface below, the ceiling above). Every
/// control is at least 44 points.
private struct ReviewHeightControls: View {
    let model: RoomReviewModel

    var body: some View {
        VStack(spacing: 8) {
            // An AerosolSense stays on its surface: no raise or lower (the banner says why).
            let raisable = model.placementSession?.placement?.canBeRaised ?? true
            if raisable {
                NudgeHoldButton(model: model, direction: .up, systemImage: "arrow.up", label: "Raise", accelerates: true, size: 56)
                if let height = model.placementHeightValue {
                    Text(height)
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityLabel("\(ReviewHeightColumn.label), \(height)")
                        .accessibilityIdentifier("review.place.heightValue")
                }
                NudgeHoldButton(model: model, direction: .down, systemImage: "arrow.down", label: "Lower", accelerates: true, size: 56)
            }
            if model.placementSession?.placement?.facing != nil {
                if raisable { Divider().frame(width: 44) }
                ReviewFacingDial(model: model)
            }
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.place.height")
    }
}

/// A press starts one step at once and repeats while held. A plain Button cannot change its step
/// size while held, so the press is tracked with a zero-distance drag. VoiceOver gets one step
/// per activation.
private struct NudgeHoldButton: View {
    let model: RoomReviewModel
    let direction: PlacementNudge
    let systemImage: String
    let label: String
    let accelerates: Bool
    let size: CGFloat

    @State private var repeatTask: Task<Void, Never>?
    /// Apple's smallest comfortable touch target. A smaller arrow keeps its look inside it.
    private static let minimumTouchSize: CGFloat = 44

    private var isEnabled: Bool { model.canNudgePlacement(direction) }

    var body: some View {
        Image(systemName: systemImage)
            .font(size > 44 ? .title2.weight(.semibold) : .body)
            .frame(width: size, height: size)
            .background(isEnabled ? Color.accentColor.opacity(repeatTask == nil ? 0.15 : 0.35) : Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
            .frame(width: max(size, Self.minimumTouchSize), height: max(size, Self.minimumTouchSize))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in startIfNeeded() }
                    .onEnded { _ in stop() }
            )
            .onChange(of: isEnabled) { _, enabled in if !enabled { stop() } }
            .onDisappear { stop() }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.nudgePlacement(direction) }
            .accessibilityIdentifier("review.place.nudge.\(direction.rawValue)")
            // Outermost, so the accessibility element itself reports it is not enabled at a limit.
            .disabled(!isEnabled)
    }

    private func startIfNeeded() {
        guard repeatTask == nil, isEnabled else { return }
        model.nudgePlacement(direction)
        let start = Date()
        repeatTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(NudgeHold.initialDelaySeconds))
            while !Task.isCancelled, model.canNudgePlacement(direction) {
                let held = Date().timeIntervalSince(start)
                model.nudgePlacement(direction, stepMeters: NudgeHold.stepMeters(heldSeconds: held, accelerates: accelerates))
                try? await Task.sleep(for: .seconds(NudgeHold.repeatIntervalSeconds))
            }
        }
    }

    private func stop() {
        repeatTask?.cancel()
        repeatTask = nil
    }
}
