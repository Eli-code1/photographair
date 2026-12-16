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
    /// Audit PIPE-10: an answer is kept with the facts and the suggester it came from, and used again only for the same
    /// facts from the same suggester, so a sheet opened later with the room known, or with the camera off, asks again.
    private struct Cached {
        let features: VentFeatureSummary
        let suggester: VentSuggester
        let suggestion: VentTypeSuggestion
    }
    @ObservationIgnored private var cache: [UUID: Cached] = [:]
    /// The line review of 2026-12-16: an ask still running is joined only by an ask for the same facts from the same
    /// suggester, and only its own ask clears it, so an ask with new facts never takes the old facts' answer.
    private struct Running {
        let features: VentFeatureSummary
        let suggester: VentSuggester
        let token: UUID
        let task: Task<VentTypeSuggestion, Never>
    }
    @ObservationIgnored private var inFlight: [UUID: Running] = [:]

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
        isEnabled() ? cache[candidateID]?.suggestion : nil
    }

    /// Nil when the feature is switched off. The suggesters run off the main actor; the caller
    /// must check `Task.isCancelled` after the await before using the result, because the sheet
    /// that asked may have closed in the meantime (the result is still cached for next time).
    func suggestion(for candidateID: UUID, features: VentFeatureSummary) async -> VentTypeSuggestion? {
        guard isEnabled() else { return nil }
        let availability = availabilityProvider()
        let cameraRuns = cameraRunsInARoom()
        var routedCameraRuns = cameraRuns
        #if DEBUG
        if debugAsksModelWhileCameraRuns { routedCameraRuns = false }
        #endif
        let choice = VentSuggestionRouting.suggester(availability: availability, cameraRunsInARoom: routedCameraRuns)
        if let cached = cache[candidateID], cached.features == features, cached.suggester == choice { return cached.suggestion }
        let running: Running
        var askedAt: ContinuousClock.Instant?
        if let joined = inFlight[candidateID], joined.features == features, joined.suggester == choice {
            running = joined
        } else {
            AppLog.record("hvac", VentSuggestionRouting.askedLine(candidateID: candidateID, suggester: choice, availability: availability, cameraRunsInARoom: cameraRuns))
            let suggester: any VentTypeSuggesting = choice == .languageModel ? modelSuggester : rulesSuggester
            askedAt = .now
            let task = Task.detached(priority: .userInitiated) { await suggester.suggest(for: features) }
            running = Running(features: features, suggester: choice, token: UUID(), task: task)
            inFlight[candidateID] = running
        }
        let result = await running.task.value
        if let askedAt {
            let elapsed = askedAt.duration(to: .now)
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            AppLog.record("hvac", VentSuggestionRouting.answeredLine(candidateID: candidateID, suggestion: result, seconds: seconds))
        }
        if inFlight[candidateID]?.token == running.token { inFlight[candidateID] = nil }
        // Audit PIPE-10: an answer that comes after the switch was turned off is not kept.
        guard isEnabled() else { return nil }
        cache[candidateID] = Cached(features: features, suggester: choice, suggestion: result)
        return result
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
