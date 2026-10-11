import Foundation
import IndoorAirMapperCore
import Observation

/// Picks the suggester (Apple Intelligence when available and no camera of a room runs, built-in
/// rules otherwise, task 61), respects the feature flag, and keeps one suggestion per candidate
/// in memory for as long as the app runs, so reopening the confirm sheet for the same candidate
/// never asks again. Nothing is written to disk: a suggestion becomes data only when the person confirms (see
/// `VentTypeSuggestionRecord`).
@MainActor
@Observable
final class VentTypeSuggestionService {
    /// Set by `AppEnvironment` once it exists, so the Settings toggle takes effect immediately.
    @ObservationIgnored var isEnabled: @MainActor () -> Bool
    /// Set by `AppEnvironment`: true while the shared session holds a room, so its camera is on.
    /// Then the rules answer and the language model is not asked (task 61, `VentSuggestionRouting`).
    @ObservationIgnored var cameraRunsInARoom: @MainActor () -> Bool = { false }
    #if DEBUG
    /// The self test `confirmSheet`: one round asks the model while the camera runs, as before task 61.
    @ObservationIgnored var debugAsksModelWhileCameraRuns = false
    #endif
    @ObservationIgnored private let availabilityProvider: @Sendable () -> VentSuggestionAvailability
    @ObservationIgnored private let modelSuggester: any VentTypeSuggesting
    @ObservationIgnored private let rulesSuggester = RuleBasedVentTypeSuggester()
    @ObservationIgnored private var cache: [UUID: VentTypeSuggestion] = [:]
    @ObservationIgnored private var inFlight: [UUID: Task<VentTypeSuggestion, Never>] = [:]

    init(
        isEnabled: @escaping @MainActor () -> Bool = { true },
        availability: @escaping @Sendable () -> VentSuggestionAvailability = { AppleIntelligenceVentTypeSuggester.currentAvailability() },
        modelSuggester: any VentTypeSuggesting = AppleIntelligenceVentTypeSuggester()
    ) {
        self.isEnabled = isEnabled
        self.availabilityProvider = availability
        self.modelSuggester = modelSuggester
    }

    var availability: VentSuggestionAvailability {
        isEnabled() ? availabilityProvider() : .turnedOff
    }

    /// For the System Status row and Settings.
    var availabilityDescription: String {
        VentSuggestionText.availability(availability)
    }

    func cachedSuggestion(for candidateID: UUID) -> VentTypeSuggestion? {
        isEnabled() ? cache[candidateID] : nil
    }

    /// Nil when the feature is switched off. The suggesters run off the main actor; the caller
    /// must check `Task.isCancelled` after the await before using the result, because the sheet
    /// that asked may have closed in the meantime (the result is still cached for next time).
    func suggestion(for candidateID: UUID, features: VentFeatureSummary) async -> VentTypeSuggestion? {
        guard isEnabled() else { return nil }
        if let cached = cache[candidateID] { return cached }
        let task: Task<VentTypeSuggestion, Never>
        var askedAt: ContinuousClock.Instant?
        if let running = inFlight[candidateID] {
            task = running
        } else {
            let availability = availabilityProvider()
            let cameraRuns = cameraRunsInARoom()
            var routedCameraRuns = cameraRuns
            #if DEBUG
            if debugAsksModelWhileCameraRuns { routedCameraRuns = false }
            #endif
            let choice = VentSuggestionRouting.suggester(availability: availability, cameraRunsInARoom: routedCameraRuns)
            AppLog.record("hvac", VentSuggestionRouting.askedLine(candidateID: candidateID, suggester: choice, availability: availability, cameraRunsInARoom: cameraRuns))
            let suggester: any VentTypeSuggesting = choice == .languageModel ? modelSuggester : rulesSuggester
            askedAt = .now
            task = Task.detached(priority: .userInitiated) { await suggester.suggest(for: features) }
            inFlight[candidateID] = task
        }
        let result = await task.value
        if let askedAt {
            let elapsed = askedAt.duration(to: .now)
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            AppLog.record("hvac", VentSuggestionRouting.answeredLine(candidateID: candidateID, suggestion: result, seconds: seconds))
        }
        inFlight[candidateID] = nil
        cache[candidateID] = result
        return isEnabled() ? result : nil
    }

    /// For the DEBUG test screen: always asks again, never caches, and reports what happened.
    func diagnosticAttempt(for features: VentFeatureSummary) async -> VentSuggestionAttempt? {
        guard isEnabled() else { return nil }
        let suggester = AppleIntelligenceVentTypeSuggester()
        return await Task.detached(priority: .userInitiated) { await suggester.attempt(for: features) }.value
    }

    func clearCache() {
        cache.removeAll()
    }
}
