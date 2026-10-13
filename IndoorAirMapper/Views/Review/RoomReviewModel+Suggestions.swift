import Foundation
import simd
import IndoorAirMapperCore

/// The open "Suggest a Spot" panel. The suggestions themselves come from the package's
/// `PlacementGuidanceAdvisor`; this only holds what is on screen.
struct ReviewSuggestionState: Equatable {
    var samplerType: String?
    /// "I have a tripod". Off: only furniture tops, no spot that needs a stand.
    var standAvailable = true
    /// Nil until the first answer arrives.
    var result: PlacementGuidanceResult?
    var isComputing = false
    /// Set only when an answer takes longer than `suggestionProgressDelaySeconds`, so a quick
    /// answer does not flash a spinner.
    var showsProgress = false
    /// The spot tapped on the model or in the list.
    var selectedID: UUID?
    /// The spot turned into the placement ghost by "Place Here" in the panel. Its pale ghost is hidden,
    /// because the placement ghost now stands there.
    var acceptedID: UUID?
    /// Set when "Place Here" in the panel found nothing below the spot to stand on.
    var useFailed = false

    var selectedSuggestion: PlacementGuidanceSuggestion? {
        result?.suggestions.first { $0.id == selectedID }
    }
}

/// Everything the suggestions depend on. When it changes they are worked out again.
struct ReviewSuggestionInput: Equatable {
    var samplerType: String?
    var standAvailable: Bool
    var hvac: [HVACAnnotation]
    var samplers: [SamplerAnnotation]
    var hasGeometry: Bool
}

extension RoomReviewModel {
    static let suggestionProgressDelaySeconds: Double = 0.5
    /// Room around the suggested spots when the camera frames them, so the walls near them show.
    private static let suggestionFramingMarginMeters: Float = 1.0

    /// "Suggest a Spot" is offered for a room with a room model, when nothing else is being placed
    /// or while placing a new sampler. Without a room model there is nothing to suggest a spot on.
    var canSuggestSpot: Bool {
        guard isLoaded, hasGeometry else { return false }
        if let session = placementSession {
            if case .sampler = session.goal { return !session.isSaving }
            return false
        }
        return true
    }

    /// Opens the panel for a sampler of `samplerType`. Placing starts too (when the room was
    /// scanned), so that "Place Here" in the panel and placing by hand are both one tap away.
    func suggestSpot(samplerType: String?) {
        guard canSuggestSpot else { return }
        if placementSession == nil {
            beginPlacement(.sampler(type: samplerType))
        }
        var state = ReviewSuggestionState(samplerType: samplerType, standAvailable: standAvailableForProject)
        if case .sampler(let type) = placementSession?.goal { state.samplerType = type }
        suggestionState = state
    }

    /// Remembered per project on this iPad: whether the team has a tripod is a matter of the
    /// project's kit, not of one room. Only a convenience, so it is kept in the app's defaults and
    /// not in the project file or the export.
    private var standAvailableDefaultsKey: String { "suggestion.standAvailable.\(projectID.uuidString)" }

    private var standAvailableForProject: Bool {
        UserDefaults.standard.object(forKey: standAvailableDefaultsKey) as? Bool ?? true
    }

    func setStandAvailable(_ available: Bool) {
        UserDefaults.standard.set(available, forKey: standAvailableDefaultsKey)
        suggestionState?.standAvailable = available
        suggestionState?.selectedID = nil
    }

    /// "Place by Hand" or "Close": the panel goes, placing (if any) goes on as usual.
    func closeSuggestions() {
        suggestionState = nil
    }

    var suggestionInput: ReviewSuggestionInput? {
        guard let state = suggestionState else { return nil }
        return ReviewSuggestionInput(samplerType: state.samplerType, standAvailable: state.standAvailable, hvac: annotations.hvac, samplers: annotations.samplers, hasGeometry: hasGeometry)
    }

    /// Works the suggestions out off the main thread. Called by the panel whenever
    /// `suggestionInput` changes, so a vent or sampler added or removed gives new suggestions.
    func computeSuggestions() async {
        guard let state = suggestionState else { return }
        let roomID = roomID
        // Task 30: the current door and window states, as the drawing and the airflow view use them.
        let geometry = openings.currentGeometry(geometry)
        let annotations = annotations
        let samplerType = state.samplerType
        let standAvailable = state.standAvailable
        suggestionState?.isComputing = true
        let progress = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.suggestionProgressDelaySeconds))
            guard !Task.isCancelled, let self, self.suggestionState?.isComputing == true else { return }
            self.suggestionState?.showsProgress = true
        }
        let result = await Task.detached(priority: .userInitiated) {
            PlacementSuggestionRequest.advise(roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerType, standAvailable: standAvailable, now: Date())
        }.value
        progress.cancel()
        guard !Task.isCancelled, suggestionState != nil else { return }
        let isFirstAnswer = suggestionState?.result == nil
        suggestionState?.result = result
        suggestionState?.isComputing = false
        suggestionState?.showsProgress = false
        // The best spot is picked from the start, so "Place Here" in the panel is ready at once.
        if !result.suggestions.contains(where: { $0.id == suggestionState?.selectedID }) {
            suggestionState?.selectedID = result.suggestions.first?.id
            // Design batch C: the picked spot is where the ghost stands, ready to adjust.
            useSelectedSuggestion()
        }
        if isFirstAnswer { frameSuggestions(result.suggestions) }
    }

    /// "I have a tripod" only for a sampler type that can go on one (not an AerosolSense).
    var suggestionTripodApplies: Bool {
        PlacementGuidance.generalGuidance.canStandOnAStand(suggestionState?.samplerType)
    }

    var suggestionHiddenGhostID: UUID? { suggestionState?.acceptedID }

    /// Design batch C: picking a spot (in the list or on its plate) moves the placement ghost there,
    /// so it can be dragged, raised or turned before Place Here.
    func selectSuggestion(_ id: UUID) {
        suggestionState?.selectedID = id
        suggestionState?.useFailed = false
        if suggestionState?.acceptedID != id { useSelectedSuggestion() }
    }

    /// "Place Here" in the panel needs a spot picked and a new sampler being placed.
    var canUseSelectedSuggestion: Bool {
        guard suggestionState?.selectedSuggestion != nil, let session = placementSession, !session.isSaving else { return false }
        if case .sampler = session.goal { return true }
        return false
    }

    /// The picked spot becomes the normal placement ghost at the suggested intake height, with the
    /// arrows, the banner, and the stand as for a tapped spot. The person adjusts it and places it.
    func useSelectedSuggestion() {
        guard canUseSelectedSuggestion, let suggestion = suggestionState?.selectedSuggestion else { return }
        if setGhost(position: suggestion.intakePosition.simd) {
            // The ghost takes the suggested facing; the dial and two fingers still change it.
            if let yaw = suggestion.facingYawRadians, yaw.isFinite {
                placementSession?.placement?.setFacing(SIMD3<Float>(sin(yaw), 0, cos(yaw)))
            }
            suggestionState?.acceptedID = suggestion.id
            suggestionState?.useFailed = false
        } else {
            suggestionState?.useFailed = true
        }
    }

    /// Design batch C: "Place Here" in the panel does what Place Here in the banner does: the ghost
    /// (at the picked spot, perhaps adjusted since) is placed and its form opens.
    func placeAtSelectedSuggestion() async {
        if suggestionState?.acceptedID == nil || suggestionState?.acceptedID != suggestionState?.selectedID {
            useSelectedSuggestion()
        }
        guard suggestionState?.useFailed == false, suggestionState?.acceptedID != nil else { return }
        await confirmPlacement()
    }

    /// The provenance of a sampler saved at `position` (its intake): the suggestion's while the
    /// ghost stayed near the accepted spot, otherwise `otherwise` (`PlacementSuggestionAcceptance`).
    func samplerProvenance(placedAt position: SIMD3<Float>, yaw: Float?, otherwise: AnnotationProvenance) -> AnnotationProvenance {
        PlacementSuggestionAcceptance.provenance(placedIntakeAt: position, placedYawRadians: yaw, accepted: acceptedSuggestion, from: suggestionState?.result, otherwise: otherwise)
    }

    private var acceptedSuggestion: PlacementGuidanceSuggestion? {
        suggestionState.flatMap { state in state.result?.suggestions.first { $0.id == state.acceptedID } }
    }

    /// "Facing: as suggested" in the placement form, from the same rule the saved provenance uses.
    var suggestedFacingFormText: String? {
        guard let placement = placementSession?.placement, placement.facing != nil, acceptedSuggestion?.facingYawRadians != nil else { return nil }
        let base = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        switch samplerProvenance(placedAt: placement.position, yaw: placement.yawRadians, otherwise: base).facing {
        case .suggested: return "Facing: as suggested"
        case .suggestedThenTurnedByUser: return "Facing: turned from the suggested way"
        case .setByUser, nil: return nil
        }
    }

    /// The camera moves so that every suggested spot, from the floor to its intake, is in view.
    private func frameSuggestions(_ suggestions: [PlacementGuidanceSuggestion]) {
        // The floor under each spot is its base less the base's height above the floor.
        let points = suggestions.flatMap { suggestion -> [SIMD3<Float>] in
            var floor = suggestion.basePosition.simd
            floor.y -= Float(suggestion.baseHeightAboveFloorMeters)
            return [floor, suggestion.intakePosition.simd]
        }
        guard let first = points.first else { return }
        var low = first
        var high = first
        for point in points {
            low = simd_min(low, point)
            high = simd_max(high, point)
        }
        let margin = SIMD3<Float>(Self.suggestionFramingMarginMeters, 0, Self.suggestionFramingMarginMeters)
        animateCamera(to: ReviewCameraFraming.camera(
            boundsMin: low - margin,
            boundsMax: high + margin,
            viewportAspect: viewportAspect,
            verticalFOVRadians: Self.verticalFOVRadians,
            topView: viewMode == .top,
            projection: viewMode == .top ? .orthographic : .perspective
        ))
    }
}
