import Foundation

/// Makes model output safe to show and store. Model text is untrusted: it may contain line breaks,
/// run long, or state a probability the model has no way to know (spec §31).
public enum VentSuggestionSanitizer {
    public static let maximumReasonLength = 240

    /// Trims, removes line breaks, drops every sentence with percent or probability wording, caps
    /// the reason, downgrades an `unlikelyVent` to type `unknown`, keeps `unknown` at low
    /// confidence, and caps confidence at medium: the model sees the same text features as the
    /// rules and no image, so it has no grounds to be more certain than they are.
    public static func sanitize(_ raw: VentTypeSuggestion, fallback: VentTypeSuggestion) -> VentTypeSuggestion {
        var result = raw
        result.reason = cleanReason(raw.reason)
        if result.likelihood == .unlikelyVent { result.suggestedType = .unknown }
        if result.suggestedType == .unknown {
            result.confidence = .low
        } else if result.confidence == .high {
            result.confidence = .medium
        }
        return result
    }

    /// Applied after `sanitize`. The model sees the same text features as the rules and no image,
    /// so it has no evidence the rules lack; on the evaluation runs it called an ambiguous ceiling
    /// rectangle a supply and a floor grille "likely a vent". It may therefore only move toward
    /// caution: the same type or `unknown`, the same or a lower likelihood, and never more
    /// confidence than the rules. A bolder answer is replaced by the rules result itself, with
    /// source `rules`, so the label under the suggestion stays truthful.
    public static func guarded(_ model: VentTypeSuggestion, rules: VentTypeSuggestion) -> VentTypeSuggestion {
        let typeIsAllowed = model.suggestedType == rules.suggestedType || model.suggestedType == .unknown
        guard typeIsAllowed, rank(model.likelihood) <= rank(rules.likelihood) else { return rules }
        var result = model
        result.confidence = rank(model.confidence) <= rank(rules.confidence) ? model.confidence : rules.confidence
        if result.suggestedType == .unknown { result.confidence = .low }
        return result
    }

    private static func rank(_ likelihood: VentLikelihood) -> Int {
        switch likelihood {
        case .unlikelyVent: return 0
        case .unsure: return 1
        case .likelyVent: return 2
        }
    }

    private static func rank(_ confidence: HVACConfidenceLevel) -> Int {
        switch confidence {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        }
    }

    /// For raw names from a model. A name outside `HVACType`, `VentLikelihood`, or
    /// `HVACConfidenceLevel` rejects the whole answer, and the fallback (the rules result) is used.
    public static func sanitize(
        typeName: String,
        likelihoodName: String,
        confidenceName: String,
        reason: String,
        source: VentSuggestionSource,
        fallback: VentTypeSuggestion
    ) -> VentTypeSuggestion {
        let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let type = HVACType(rawValue: trim(typeName)),
              let likelihood = VentLikelihood(rawValue: trim(likelihoodName)),
              let confidence = HVACConfidenceLevel(rawValue: trim(confidenceName)) else {
            return fallback
        }
        let raw = VentTypeSuggestion(suggestedType: type, likelihood: likelihood, confidence: confidence, reason: reason, source: source)
        return sanitize(raw, fallback: fallback)
    }

    /// Sentence-level removal reads better than cutting words out of a sentence, and a sentence
    /// built around a made-up probability says nothing useful once the number is gone.
    private static func cleanReason(_ reason: String) -> String {
        let flattened = reason
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let kept = sentences(in: flattened).filter { !mentionsProbability($0) }
        let joined = kept.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return VentSuggestionText.noReasonGiven }
        return capped(joined)
    }

    private static func sentences(in text: String) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { substring, _, _, _ in
            if let sentence = substring?.trimmingCharacters(in: .whitespaces), !sentence.isEmpty { result.append(sentence) }
        }
        return result.isEmpty && !text.isEmpty ? [text] : result
    }

    private static let probabilityPatterns = [
        #"%"#,
        #"(?i)\bper\s?cent"#,
        #"(?i)probabilit"#,
        #"(?i)\blikelihood\s+of\s+\d"#,
        #"(?i)\b\d+(\.\d+)?\s*(out of|in)\s*\d+\b"#,
        #"(?i)\bconfidence\s*(score|of|:)?\s*\d"#,
        #"\b0\.\d+\b(?!\s*(m\b|meters?|metres?))"#,
    ]

    private static func mentionsProbability(_ sentence: String) -> Bool {
        probabilityPatterns.contains { sentence.range(of: $0, options: .regularExpression) != nil }
    }

    /// Cuts at the last word break that fits, so the reason never ends mid-word.
    private static func capped(_ text: String) -> String {
        guard text.count > maximumReasonLength else { return text }
        let limit = maximumReasonLength - 1
        let prefix = String(text.prefix(limit))
        let cut = prefix.lastIndex(of: " ").map { String(prefix[..<$0]) } ?? prefix
        return cut.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }
}
