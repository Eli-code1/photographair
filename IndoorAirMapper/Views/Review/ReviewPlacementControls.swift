import SwiftUI
import IndoorAirMapperCore

/// "Add" in the review's toolbar: what to place on the room model. HVAC asks for the type in a
/// submenu, as the AR screen's HVAC menu does.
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
                hvacTypeButtons { model.beginPlacement(.hvac($0)) }
            } label: {
                Label("HVAC Feature", systemImage: "fan")
            }
            .accessibilityIdentifier("review.add.hvac")
            Button("Reference Point", systemImage: "mappin") { model.beginPlacement(.referencePoint) }
                .accessibilityIdentifier("review.add.referencePoint")
        } label: {
            Label("Add", systemImage: "plus")
        }
        .disabled(!model.canPlaceOnModel)
        .accessibilityIdentifier("review.add")
    }
}

/// Drawn over the 3D view while placing: the banner with what to do and what was hit, the large
/// up and down arrows beside it (the main way to raise a sampler onto its stand), and the smaller
/// horizontal nudges. Orbit, pan, and zoom keep working around them.
struct ReviewPlacementOverlay: View {
    let model: RoomReviewModel

    var body: some View {
        if let session = model.placementSession {
            VStack(alignment: .trailing, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    if session.placement != nil {
                        ReviewHeightControls(model: model)
                    }
                    ReviewPlacementBanner(model: model, session: session)
                }
                Spacer()
                if session.placement != nil {
                    ReviewHorizontalNudgeControls(model: model)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }
}

private struct ReviewPlacementBanner: View {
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
                Text(RoomModelPlacementText.orbitHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let placement = session.placement, !placement.canBeRaised {
                Text(RoomModelPlacementText.cannotBeRaised)
                    .font(.callout)
                    .accessibilityIdentifier("review.place.noRaise")
            }
            ReviewSuggestSpotButton(model: model)
            HStack(spacing: 10) {
                Button("Cancel", role: .cancel) { model.cancelPlacement() }
                    .buttonStyle(.bordered)
                    .disabled(session.isSaving)
                    .accessibilityIdentifier("review.place.cancel")
                Button("Place Here") { Task { await model.confirmPlacement() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(session.placement == nil || session.isSaving)
                    .accessibilityIdentifier("review.place.confirm")
            }
            // At least 44 points high, like every control while placing.
            .controlSize(.large)
        }
        .padding(12)
        .frame(maxWidth: 360, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.place.banner")
    }
}

/// Task 45: where a tap lands. No part is active until the person or the app picks one; a tap then
/// lands on what it hits, as before.
private struct ReviewPlacementSurfacePicker: View {
    let model: RoomReviewModel
    let session: ReviewPlacementSession

    var body: some View {
        Picker("Lands on", selection: Binding(get: { session.surface }, set: { model.choosePlacementSurface($0) })) {
            ForEach(session.surfaceChoices) { surface in
                Text(surface.title).tag(Optional(surface))
                    .accessibilityIdentifier("review.place.surface.\(surface.rawValue)")
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .disabled(session.isSaving)
        .accessibilityIdentifier("review.place.surface")
    }
}

/// Up and down, large enough for a thumb. One tap is 1 cm; holding repeats and after about a
/// second moves 5 cm per step (`NudgeHold`). The 10 cm buttons are for big jumps. A button is
/// disabled at its limit (the surface below, the ceiling above).
private struct ReviewHeightControls: View {
    let model: RoomReviewModel

    var body: some View {
        VStack(spacing: 8) {
            // An AerosolSense stays on its surface: no raise or lower (the banner says why).
            let raisable = model.placementSession?.placement?.canBeRaised ?? true
            if raisable {
                NudgeHoldButton(model: model, direction: .up, systemImage: "arrow.up", label: "Raise", accelerates: true, size: 56)
                Text("1 cm").font(.caption2).foregroundStyle(.secondary)
                NudgeHoldButton(model: model, direction: .down, systemImage: "arrow.down", label: "Lower", accelerates: true, size: 56)
                Divider().frame(width: 44)
                stepButton(.up, title: "+10 cm", identifier: "up10")
                stepButton(.down, title: "-10 cm", identifier: "down10")
            }
            if model.placementSession?.placement?.facing != nil {
                if raisable { Divider().frame(width: 44) }
                HStack(spacing: 6) {
                    turnButton(.left, systemImage: "arrow.counterclockwise", label: "Turn left")
                    turnButton(.right, systemImage: "arrow.clockwise", label: "Turn right")
                }
                ReviewFacingDial(model: model)
            }
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.place.height")
    }

    /// 15 degrees per tap about the vertical axis; holding repeats. The device stays upright.
    private func turnButton(_ direction: PlacementTurn, systemImage: String, label: String) -> some View {
        Button { model.turnPlacement(direction) } label: {
            Image(systemName: systemImage).font(.title3).frame(width: 44, height: 44)
        }
        .buttonStyle(.bordered)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier("review.place.turn.\(direction.rawValue)")
    }

    private func stepButton(_ direction: PlacementNudge, title: String, identifier: String) -> some View {
        // The size is on the label, inside the bordered shape, so the whole 44 point button is drawn and takes taps.
        Button { model.nudgePlacement(direction, stepMeters: RoomModelPlacement.largeNudgeStepMeters) } label: {
            Text(title).frame(minWidth: 44, minHeight: 44)
        }
            .font(.callout.monospacedDigit())
            .buttonStyle(.bordered)
            .disabled(!model.canNudgePlacement(direction))
            .accessibilityLabel(direction == .up ? "Raise 10 centimeters" : "Lower 10 centimeters")
            .accessibilityIdentifier("review.place.nudge.\(identifier)")
    }
}

/// Task 45: the facing seen from above, as the screen shows the room. Dragging on it points the
/// front at the finger, in steps of 5 degrees.
private struct ReviewFacingDial: View {
    let model: RoomReviewModel
    private static let size: CGFloat = 96

    var body: some View {
        let direction = model.placementDialDirection ?? SIMD2(0, 1)
        let radius = Self.size / 2
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.12))
            Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1)
            Path { path in
                let center = CGPoint(x: radius, y: radius)
                let tip = CGPoint(x: radius + CGFloat(direction.x) * (radius - 10), y: radius + CGFloat(direction.y) * (radius - 10))
                path.move(to: center)
                path.addLine(to: tip)
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            Circle()
                .fill(Color.accentColor)
                .frame(width: 14, height: 14)
                .offset(x: CGFloat(direction.x) * (radius - 10), y: CGFloat(direction.y) * (radius - 10))
            Circle().fill(Color.secondary).frame(width: 8, height: 8)
        }
        .frame(width: Self.size, height: Self.size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    model.setPlacementYaw(fromDial: SIMD2(Float(value.location.x - radius), Float(value.location.y - radius)))
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Facing")
        .accessibilityValue(model.placementDialValue ?? "")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.stepPlacementYaw(by: 1)
            case .decrement: model.stepPlacementYaw(by: -1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("review.place.dial")
    }
}

/// Along the floor, following the screen. Smaller than the height controls on purpose.
private struct ReviewHorizontalNudgeControls: View {
    let model: RoomReviewModel

    var body: some View {
        // No spacing: each arrow's touch area is 44 points, larger than the arrow it holds.
        VStack(spacing: 0) {
            Text("Nudge 1 cm").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            NudgeHoldButton(model: model, direction: .away, systemImage: "arrow.up", label: "Away, toward the top of the screen", accelerates: false, size: 34)
            HStack(spacing: 0) {
                NudgeHoldButton(model: model, direction: .left, systemImage: "arrow.left", label: "Left on the screen", accelerates: false, size: 34)
                NudgeHoldButton(model: model, direction: .right, systemImage: "arrow.right", label: "Right on the screen", accelerates: false, size: 34)
            }
            NudgeHoldButton(model: model, direction: .toward, systemImage: "arrow.down", label: "Closer, toward the bottom of the screen", accelerates: false, size: 34)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.place.nudge")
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
