import Foundation
import IndoorAirMapperCore
import Observation

/// Picks the suggester (Apple Intelligence when available, built-in rules otherwise), respects the
/// feature flag, and keeps one suggestion per candidate in memory for as long as the app runs, so
/// reopening the confirm sheet for the same candidate never asks the model twice. Nothing is
/// written to disk: a suggestion becomes data only when the person confirms (see
/// `VentTypeSuggestionRecord`).
@MainActor
@Observable
final class VentTypeSuggestionService {
    /// Set by `AppEnvironment` once it exists, so the Settings toggle takes effect immediately.
    @ObservationIgnored var isEnabled: @MainActor () -> Bool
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
        if let running = inFlight[candidateID] {
            task = running
        } else {
            let suggester: any VentTypeSuggesting = availabilityProvider() == .available ? modelSuggester : rulesSuggester
            task = Task.detached(priority: .userInitiated) { await suggester.suggest(for: features) }
            inFlight[candidateID] = task
        }
        let result = await task.value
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
