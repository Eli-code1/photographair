import SwiftUI
import IndoorAirMapperCore

/// The side panel while "Suggest a Spot" is open: the package's suggestions in its order, what
/// the room lacked, and the fixed note. Every word comes from `PlacementGuidanceResult`.
struct ReviewSuggestionPanel: View {
    let model: RoomReviewModel
    @State private var whyHere: ReviewWhyHereItem?
    @State private var isShowingAbout = false
    @State private var showsNotKnown = false

    var body: some View {
        List {
            if let state = model.suggestionState {
                content(state)
            }
        }
        .accessibilityIdentifier("review.suggestion.panel")
        // Pinned under the list, so the main action never scrolls away or is squeezed by the rows.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ReviewUseSpotBar(model: model)
        }
        .task(id: model.suggestionInput) { await model.computeSuggestions() }
        .sheet(item: $whyHere) { item in
            ReviewWhyHereSheet(item: item)
        }
        .sheet(isPresented: $isShowingAbout) {
            ReviewAboutGuidanceSheet(guidance: .generalGuidance, note: PlacementGuidanceAdvisor.note)
        }
    }

    @ViewBuilder
    private func content(_ state: ReviewSuggestionState) -> some View {
        Section {
            if model.suggestionTripodApplies {
                Toggle("I have a tripod", isOn: Binding(get: { state.standAvailable }, set: { model.setStandAvailable($0) }))
                    .accessibilityIdentifier("review.suggestion.tripod")
            } else {
                Text(RoomModelPlacementText.cannotBeRaised)
                    .accessibilityIdentifier("review.suggestion.noTripod")
            }
            if state.showsProgress || (state.result == nil && state.isComputing) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for good spots")
                        .foregroundStyle(.secondary)
                }
                .opacity(state.showsProgress ? 1 : 0)
                .accessibilityIdentifier("review.suggestion.progress")
            }
            if let result = state.result {
                Text(result.summary)
                    .accessibilityIdentifier("review.suggestion.summary")
                // The fixed note in one line, always on the first view; the whole note is in About
                // This Guidance and in Why Here?.
                Text(PlacementGuidanceAdvisor.shortNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("review.suggestion.note")
            }
        } header: {
            HStack {
                Text("Suggested Spots").font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
                Spacer()
                Button("Close") { model.closeSuggestions() }
                    .textCase(nil)
                    .accessibilityIdentifier("review.suggestion.close")
            }
        }
        if let result = state.result {
            suggestionRows(result, selectedID: state.selectedID)
            notKnownSection(result)
            if result.suggestions.isEmpty, model.placementSession != nil {
                Section {
                    Button("Place by Hand", systemImage: ReviewSuggestionSymbols.placeByHand) { model.closeSuggestions() }
                        .accessibilityIdentifier("review.suggestion.placeByHand")
                }
            }
            Section {
                Button("About This Guidance", systemImage: ReviewSuggestionSymbols.about) { isShowingAbout = true }
                    .accessibilityIdentifier("review.suggestion.about")
            }
        }
    }

    @ViewBuilder
    private func suggestionRows(_ result: PlacementGuidanceResult, selectedID: UUID?) -> some View {
        if !result.suggestions.isEmpty {
            Section {
                ForEach(Array(result.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    ReviewSuggestionRow(model: model, suggestion: suggestion, index: index, isSelected: suggestion.id == selectedID) {
                        whyHere = ReviewWhyHereItem(suggestion: suggestion, note: result.note)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func notKnownSection(_ result: PlacementGuidanceResult) -> some View {
        if !result.notKnown.isEmpty {
            Section {
                // Task 35: what the app did not know, on request. Marking a vent stays on the first view.
                DetailsToggle(title: "What the app did not know", isOpen: $showsNotKnown, identifier: "review.suggestion.notKnownGroup")
                if showsNotKnown {
                    ForEach(Array(result.notKnown.enumerated()), id: \.offset) { index, sentence in
                        Label(sentence, systemImage: ReviewSuggestionSymbols.notKnown)
                            .accessibilityIdentifier("review.suggestion.notKnown.\(index)")
                    }
                }
                if result.noVentsMarked {
                    Menu {
                        hvacTypeButtons { model.beginPlacement(.hvac($0)) }
                    } label: {
                        Label("Mark a Vent", systemImage: ReviewSuggestionSymbols.markVent)
                    }
                    .disabled(!model.hasGeometry)
                    .accessibilityIdentifier("review.suggestion.markVent")
                }
            }
        }
    }
}

private struct ReviewSuggestionRow: View {
    let model: RoomReviewModel
    let suggestion: PlacementGuidanceSuggestion
    let index: Int
    let isSelected: Bool
    let showWhyHere: () -> Void
    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Two buttons in one list row: each needs its own style, or the whole row becomes one button.
            Button {
                model.selectSuggestion(suggestion.id)
            } label: {
                // Task 35: the label and one line; the rest under "Details".
                VStack(alignment: .leading, spacing: 4) {
                    Label(suggestion.label, systemImage: isSelected ? ReviewSuggestionSymbols.selectedRow : ReviewSuggestionSymbols.row)
                        .font(.headline)
                    Text(suggestion.shortLine)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("review.suggestion.row.\(index)")
            DetailsToggle(title: "Details", isOpen: $showsDetails, identifier: "review.suggestion.details.\(index)")
                .font(.callout)
            if showsDetails {
                VStack(alignment: .leading, spacing: 6) {
                    Text(suggestion.sentence)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("review.suggestion.sentence.\(index)")
                    if let standLine = suggestion.standLine {
                        Text(standLine)
                            .font(.callout.weight(.medium))
                    }
                    if let note = suggestion.note {
                        Text(note)
                            .font(.callout.weight(.medium))
                    }
                    if let facing = suggestion.facing {
                        Label(facing.sentence, systemImage: ReviewSuggestionSymbols.facing)
                            .font(.callout)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("review.suggestion.facing.\(index)")
                    }
                    Button("Why here?", systemImage: ReviewSuggestionSymbols.whyHere, action: showWhyHere)
                        .buttonStyle(.borderless)
                        .font(.callout)
                        .accessibilityIdentifier("review.suggestion.why.\(index)")
                }
            }
        }
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : nil)
    }
}

/// "Suggest a Spot" in the Samplers tab: the sampler type first, since the type decides where it
/// fits and how high its intake is.
struct ReviewSuggestSpotMenu: View {
    let model: RoomReviewModel

    var body: some View {
        Menu {
            samplerTypeButtons(identifierPrefix: "review.suggest") { model.suggestSpot(samplerType: $0) }
        } label: {
            // The whole row opens the menu, not only its words.
            Label("Suggest a Spot", systemImage: ReviewSuggestionSymbols.suggest)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(!model.canSuggestSpot)
        .accessibilityIdentifier("review.suggest")
    }
}

/// "Suggest a Spot" in the placing banner, for the sampler type already chosen.
struct ReviewSuggestSpotButton: View {
    let model: RoomReviewModel

    var body: some View {
        if model.suggestionState == nil, case .sampler(let type) = model.placementSession?.goal {
            Button("Suggest a Spot", systemImage: ReviewSuggestionSymbols.suggest) { model.suggestSpot(samplerType: type) }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(!model.canSuggestSpot)
                .accessibilityIdentifier("review.place.suggest")
        }
    }
}

/// A small plate for each ghost with its label, drawn straight above the spot on screen and joined
/// to it by a short line, so it points at its own spot even when a wall hides the ghost from this
/// view. Its dashed edge matches the ghost's see-through look. Tapping it picks that spot.
struct ReviewSuggestionPlates: View {
    let model: RoomReviewModel
    /// Screen points between the spot and the middle of its plate.
    private static let leaderLength: CGFloat = 56

    var body: some View {
        GeometryReader { geometry in
            if let state = model.suggestionState, let suggestions = state.result?.suggestions {
                ZStack {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                        if suggestion.id != state.acceptedID {
                            plate(suggestion, index: index, isSelected: suggestion.id == state.selectedID, size: geometry.size)
                        }
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
    }

    @ViewBuilder
    private func plate(_ suggestion: PlacementGuidanceSuggestion, index: Int, isSelected: Bool, size: CGSize) -> some View {
        if let point = model.project(suggestion.intakePosition.simd), abs(point.x) <= 1, abs(point.y) <= 1 {
            let isBest = index == 0
            let spot = CGPoint(x: CGFloat(point.x + 1) / 2 * size.width, y: CGFloat(1 - point.y) / 2 * size.height)
            let plateCenter = CGPoint(x: spot.x, y: spot.y - Self.leaderLength)
            let tint = Color(uiColor: ReviewSuggestionGhosts.color)
            Path { path in
                path.move(to: spot)
                path.addLine(to: plateCenter)
            }
            .stroke(tint.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            .allowsHitTesting(false)
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
                .position(spot)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("\(suggestion.label) spot")
                .accessibilityIdentifier("review.suggestion.spot.\(index)")
            Button {
                model.selectSuggestion(suggestion.id)
            } label: {
                // The best spot's plate is filled, the others are outlined, so the best one reads
                // at a glance and not by color alone.
                Text(suggestion.label)
                    .font(.caption.weight(isBest ? .bold : .semibold))
                    .foregroundStyle(isBest ? Color.white : Color.primary)
                    .padding(.horizontal, isBest ? 10 : 8)
                    .padding(.vertical, isBest ? 5 : 4)
                    .background(
                        isBest ? AnyShapeStyle(tint) : isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.25)) : AnyShapeStyle(.regularMaterial),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .overlay {
                        if !isBest {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(tint.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                    }
                    .overlay {
                        if isBest, isSelected {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary, lineWidth: 2)
                        }
                    }
            }
            .buttonStyle(.plain)
            .position(plateCenter)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("review.suggestion.plate.\(index)")
        }
    }
}
