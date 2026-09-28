import Foundation
import IndoorAirMapperCore
import os
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Settings of the placement model call, in one place so the report and the diagnostics screen show what was used.
enum PlacementModelSettings {
    /// A room with eight candidates is about 1,200 to 1,800 tokens of facts. The model usually answers in a few
    /// seconds on an eligible iPad; past this the request is given up.
    static let timeoutSeconds: Double = 45
    /// Three short reasons and one sentence, with room for the structure of the answer.
    static let maximumResponseTokens = 400
    /// Shown on the diagnostics screen and printed by the self test.
    static let description = "greedy sampling, at most \(maximumResponseTokens) response tokens, timeout \(Int(timeoutSeconds)) s, new session per request"
}

/// Whether the on-device model can be asked right now. Only reads the state.
enum PlacementModelAvailability: Equatable, Sendable {
    case available
    case unavailable(PlacementReasonerError)

    var description: String {
        switch self {
        case .available: return "Available"
        case .unavailable(let reason): return reason.plainReason
        }
    }
}

/// The placement reasoner backed by Apple's on-device language model (FoundationModels, iOS 26). The model runs
/// on the iPad: the framework's `SystemLanguageModel` is documented as "an on-device large language model", and this
/// code makes no network call of its own. The system downloads the model's files itself; that is the only network
/// use and it happens outside this app.
struct AppleIntelligencePlacementReasoner: PlacementReasoner {
    /// Nil where the model can never be used on this iPad (system older than iPadOS 26, or a device without Apple
    /// Intelligence). A model that is only switched off or still downloading still gets a reasoner, which then
    /// reports that reason when asked.
    static func makeIfSupported() -> AppleIntelligencePlacementReasoner? {
        switch currentAvailability() {
        case .unavailable(.systemTooOld), .unavailable(.deviceNotEligible): return nil
        default: return AppleIntelligencePlacementReasoner()
        }
    }

    static func currentAvailability() -> PlacementModelAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return .unavailable(.deviceNotEligible)
                case .appleIntelligenceNotEnabled: return .unavailable(.appleIntelligenceNotEnabled)
                case .modelNotReady: return .unavailable(.modelNotReady)
                @unknown default: return .unavailable(.deviceNotEligible)
                }
            }
        }
        #endif
        return .unavailable(.systemTooOld)
    }

    func choosePlacement(for facts: PlacementRoomFacts) async throws -> PlacementReasonerAnswer {
        if case .unavailable(let reason) = Self.currentAvailability() { throw reason }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            return try await PlacementModelCall.run(prompt: facts.text, timeoutSeconds: PlacementModelSettings.timeoutSeconds)
        }
        #endif
        throw PlacementReasonerError.systemTooOld
    }
}

#if canImport(FoundationModels)
/// The answer shape the model must fill. Guided generation keeps it to this structure; the ids and reasons are
/// checked again by the package's sanitizer, so nothing here is trusted.
@available(iOS 26.0, macOS 26.0, *)
@Generable
struct PlacementModelAnswer {
    @Generable
    struct Choice {
        @Guide(description: "The id of a candidate spot from the list, for example C1.")
        var candidateID: String
        @Guide(description: "One short plain sentence explaining this choice from the listed facts.")
        var reason: String
    }

    @Guide(description: "Up to three chosen candidate spots, first choice first.", .maximumCount(3))
    var choices: [Choice]
    @Guide(description: "One sentence about the choice as a whole.")
    var overall: String
}

@available(iOS 26.0, macOS 26.0, *)
extension PlacementModelAnswer {
    /// The package's plain answer type. A straight field copy: the sanitizer, not this mapping, decides what is kept.
    var reasonerAnswer: PlacementReasonerAnswer {
        PlacementReasonerAnswer(
            choices: choices.map { PlacementReasonerAnswer.Choice(candidateID: $0.candidateID, reason: $0.reason) },
            overall: overall
        )
    }
}

@available(iOS 26.0, macOS 26.0, *)
private enum PlacementModelCall {
    /// Races the model against the timeout. Whichever finishes first resumes the continuation; a timed-out model
    /// call is cancelled and its late result ignored.
    static func run(prompt: String, timeoutSeconds: Double) async throws -> PlacementReasonerAnswer {
        let outcome: Result<PlacementReasonerAnswer, PlacementReasonerError> = await withCheckedContinuation { continuation in
            let gate = PlacementResumeOnce(continuation)
            let work = Task.detached(priority: .userInitiated) {
                gate.resume(with: await respond(prompt: prompt))
            }
            Task.detached {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                if gate.resume(with: .failure(.timedOut)) { work.cancel() }
            }
        }
        return try outcome.get()
    }

    private static func respond(prompt: String) async -> Result<PlacementReasonerAnswer, PlacementReasonerError> {
        let model = SystemLanguageModel.default
        if #available(iOS 26.4, macOS 26.4, *), let tooLong = await exceedsContext(prompt: prompt, model: model), tooLong {
            return .failure(.contextTooLong)
        }
        // A new session per request, so one room's answer never depends on an earlier conversation.
        let session = LanguageModelSession(model: model, instructions: SamplerPlacementPrompt.instructions)
        // Greedy sampling: the same facts give the same answer.
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: PlacementModelSettings.maximumResponseTokens)
        do {
            let response = try await session.respond(to: prompt, generating: PlacementModelAnswer.self, options: options)
            return .success(response.content.reasonerAnswer)
        } catch let error as LanguageModelSession.GenerationError {
            return .failure(map(error))
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.failed)
        }
    }

    /// Counts the tokens of the whole request before sending it (iPadOS 26.4 and later), so a room that cannot fit is
    /// retried with fewer candidates without waiting for the model. Nil when the count itself failed; the model's
    /// own error still catches an overlong request then.
    @available(iOS 26.4, macOS 26.4, *)
    private static func exceedsContext(prompt: String, model: SystemLanguageModel) async -> Bool? {
        do {
            let promptTokens = try await model.tokenCount(for: prompt)
            let instructionTokens = try await model.tokenCount(for: Instructions(SamplerPlacementPrompt.instructions))
            let schemaTokens = try await model.tokenCount(for: PlacementModelAnswer.generationSchema)
            let needed = promptTokens + instructionTokens + schemaTokens + PlacementModelSettings.maximumResponseTokens
            return needed > model.contextSize
        } catch {
            return nil
        }
    }

    private static func map(_ error: LanguageModelSession.GenerationError) -> PlacementReasonerError {
        switch error {
        case .exceededContextWindowSize: return .contextTooLong
        case .guardrailViolation: return .guardrailViolation
        case .refusal: return .refusal
        case .assetsUnavailable: return .modelNotReady
        case .rateLimited, .concurrentRequests: return .busy
        case .decodingFailure, .unsupportedGuide: return .unreadableAnswer
        case .unsupportedLanguageOrLocale: return .unsupportedLanguage
        @unknown default: return .failed
        }
    }
}

/// Resumes a continuation exactly once, from whichever task gets there first.
private final class PlacementResumeOnce<Value: Sendable>: Sendable {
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
