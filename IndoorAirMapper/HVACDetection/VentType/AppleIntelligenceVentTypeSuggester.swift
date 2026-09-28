import Foundation
import IndoorAirMapperCore
import os
#if canImport(FoundationModels)
import FoundationModels
#endif

enum VentSuggestionConstants {
    /// The on-device model usually answers in one to three seconds on an eligible iPad. Past this
    /// the confirm sheet shows the rules result instead of waiting.
    static let modelTimeoutSeconds: Double = 8
    /// The answer is three short words and one or two sentences.
    static let maximumResponseTokens = 200
}

/// One suggestion with what led to it, for the diagnostics test screen.
struct VentSuggestionAttempt: Sendable {
    var rulesResult: VentTypeSuggestion
    /// The model's fields before sanitizing, nil when the model was not asked or did not answer.
    var rawModelAnswer: String?
    var final: VentTypeSuggestion
    /// Why the rules result was used, nil when the model's answer was used.
    var fallbackReason: String?
    var elapsedSeconds: Double
}

/// Layer 2: the Apple Intelligence language model on the device reasons over the same text
/// features as the rules. The model has no image input (checked against the iOS 26.5 SDK), so it
/// never sees a photo. Every failure path returns the rules result.
struct AppleIntelligenceVentTypeSuggester: VentTypeSuggesting {
    private let rules = RuleBasedVentTypeSuggester()
    private let timeoutSeconds: Double

    init(timeoutSeconds: Double = VentSuggestionConstants.modelTimeoutSeconds) {
        self.timeoutSeconds = timeoutSeconds
    }

    func suggest(for features: VentFeatureSummary) async -> VentTypeSuggestion {
        await attempt(for: features).final
    }

    func attempt(for features: VentFeatureSummary) async -> VentSuggestionAttempt {
        let start = ContinuousClock.now
        let rulesResult = rules.suggestion(for: features)
        func finished(_ final: VentTypeSuggestion, raw: String?, fallback: String?) -> VentSuggestionAttempt {
            let elapsed = start.duration(to: .now)
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            return VentSuggestionAttempt(rulesResult: rulesResult, rawModelAnswer: raw, final: final, fallbackReason: fallback, elapsedSeconds: seconds)
        }
        let availability = Self.currentAvailability()
        guard availability == .available else {
            return finished(rulesResult, raw: nil, fallback: VentSuggestionText.availability(availability))
        }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            let prompt = VentTypeModelPrompt.prompt(for: features, rulesResult: rulesResult)
            switch await ModelCall.run(prompt: prompt, timeoutSeconds: timeoutSeconds) {
            case .answer(let answer):
                let sanitized = VentSuggestionSanitizer.sanitize(
                    typeName: answer.type, likelihoodName: answer.likelihood, confidenceName: answer.confidence,
                    reason: answer.reason, source: .appleIntelligence, fallback: rulesResult
                )
                let raw = "type \(answer.type), \(answer.likelihood), confidence \(answer.confidence). Reason: \(answer.reason)"
                guard sanitized.source == .appleIntelligence else {
                    return finished(rulesResult, raw: raw, fallback: "The answer used a name outside the allowed list.")
                }
                let final = VentSuggestionSanitizer.guarded(sanitized, rules: rulesResult)
                let bolder = final.source == .rules ? "The answer was bolder than the built-in rules allow, so the rules result is shown." : nil
                return finished(final, raw: raw, fallback: bolder)
            case .failed(let reason):
                AppLog.hvac.info("Apple Intelligence vent suggestion fell back to rules: \(reason, privacy: .public)")
                return finished(rulesResult, raw: nil, fallback: reason)
            }
        }
        #endif
        return finished(rulesResult, raw: nil, fallback: VentSuggestionText.availability(.systemTooOld))
    }

    /// Only reads the state. Nothing here changes an Apple Intelligence setting.
    static func currentAvailability() -> VentSuggestionAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return .deviceNotEligible
                case .appleIntelligenceNotEnabled: return .appleIntelligenceNotEnabled
                case .modelNotReady: return .modelNotReady
                @unknown default: return .deviceNotEligible
                }
            }
        }
        #endif
        return .systemTooOld
    }
}

#if canImport(FoundationModels)
/// Guided generation keeps every field inside the allowed names; the sanitizer checks them again
/// anyway. `reason` comes first so the model writes its reasoning before it commits to a type.
@available(iOS 26.0, macOS 26.0, *)
@Generable
struct VentTypeModelAnswer {
    @Guide(description: "One or two short plain sentences explaining the answer, with no numbers.")
    var reason: String
    @Guide(description: "Is this rectangle an air vent at all?", .anyOf(VentTypeModelPrompt.likelihoodNames))
    var likelihood: String
    @Guide(description: "The vent type. Use unknown when unsure.", .anyOf(VentTypeModelPrompt.typeNames))
    var type: String
    @Guide(description: "How sure you are of the type.", .anyOf(VentTypeModelPrompt.confidenceNames))
    var confidence: String
}

@available(iOS 26.0, macOS 26.0, *)
private enum ModelCall {
    struct Answer: Sendable {
        var reason: String
        var likelihood: String
        var type: String
        var confidence: String
    }

    enum Outcome: Sendable {
        case answer(Answer)
        case failed(String)
    }

    /// Races the model against the timeout. Whichever finishes first resumes the continuation;
    /// the loser's result is ignored, and a timed-out model call is cancelled.
    static func run(prompt: String, timeoutSeconds: Double) async -> Outcome {
        await withCheckedContinuation { continuation in
            let gate = ResumeOnce(continuation)
            let work = Task.detached(priority: .userInitiated) {
                gate.resume(with: await respond(prompt: prompt))
            }
            Task.detached {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                if gate.resume(with: .failed("Apple Intelligence took longer than \(Int(timeoutSeconds)) seconds.")) {
                    work.cancel()
                }
            }
        }
    }

    private static func respond(prompt: String) async -> Outcome {
        // A new session per request: one session answers one request at a time, and each
        // candidate is judged on its own.
        let session = LanguageModelSession(model: .default, instructions: VentTypeModelPrompt.instructions)
        // Greedy sampling so the same features give the same answer every time.
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: VentSuggestionConstants.maximumResponseTokens)
        do {
            let response = try await session.respond(to: prompt, generating: VentTypeModelAnswer.self, options: options)
            let content = response.content
            return .answer(Answer(reason: content.reason, likelihood: content.likelihood, type: content.type, confidence: content.confidence))
        } catch let error as LanguageModelSession.GenerationError {
            return .failed(describe(error))
        } catch is CancellationError {
            return .failed("The request was cancelled.")
        } catch {
            return .failed("Apple Intelligence returned an error.")
        }
    }

    private static func describe(_ error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .guardrailViolation: return "Apple Intelligence declined the request (guardrail)."
        case .refusal: return "Apple Intelligence refused to answer."
        case .exceededContextWindowSize: return "The request was too long for Apple Intelligence."
        case .assetsUnavailable: return "The Apple Intelligence model is not available right now."
        case .unsupportedLanguageOrLocale: return "Apple Intelligence does not support this language."
        case .rateLimited: return "Apple Intelligence is busy. Try again later."
        case .concurrentRequests: return "Apple Intelligence is busy with another request."
        case .decodingFailure, .unsupportedGuide: return "Apple Intelligence gave an answer that could not be read."
        @unknown default: return "Apple Intelligence returned an error."
        }
    }
}

/// Resumes a continuation exactly once, from whichever task gets there first.
private final class ResumeOnce<Value: Sendable>: Sendable {
    private let continuation: OSAllocatedUnfairLock<CheckedContinuation<Value, Never>?>

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = OSAllocatedUnfairLock(initialState: continuation)
    }

    /// Returns true when this call resumed the continuation.
    @discardableResult
    func resume(with value: Value) -> Bool {
        let pending = continuation.withLock { stored in
            defer { stored = nil }
            return stored
        }
        pending?.resume(returning: value)
        return pending != nil
    }
}
#endif
