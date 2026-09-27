import Foundation

/// Turns the model's untrusted answer into something safe to show, or rejects it. Nothing here adds content: it
/// only keeps, trims, or drops what the model said.
enum PlacementAnswerSanitizer {
    struct Sanitized: Equatable, Sendable {
        struct Choice: Equatable, Sendable {
            let candidateID: String
            let reason: String
        }

        let choices: [Choice]
        let overall: String?
    }

    static let maximumChoices = 3
    static let maximumReasonLength = 160

    /// Nil when no choice survives, which the advisor reports as "no suggestion", never a made-up one.
    /// Rules: an id must name a listed candidate (case and spaces ignored), a repeated id counts once, at most three
    /// are kept in the model's order, and a sentence whose number does not appear in the facts is dropped. A choice
    /// left with no reason is dropped.
    static func sanitize(_ answer: PlacementReasonerAnswer, facts: PlacementRoomFacts) -> Sanitized? {
        let known = Dictionary(facts.candidates.map { ($0.id.uppercased(), $0.id) }, uniquingKeysWith: { first, _ in first })
        let factNumbers = numbers(in: facts.text)
        var seen = Set<String>()
        var choices: [Sanitized.Choice] = []
        for choice in answer.choices where choices.count < maximumChoices {
            let key = choice.candidateID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard let id = known[key], !seen.contains(id) else { continue }
            seen.insert(id)
            guard let reason = clean(choice.reason, factNumbers: factNumbers) else { continue }
            choices.append(Sanitized.Choice(candidateID: id, reason: reason))
        }
        guard !choices.isEmpty else { return nil }
        return Sanitized(choices: choices, overall: clean(answer.overall, factNumbers: factNumbers))
    }

    /// Whitespace collapsed, sentences with unmatched numbers removed, capped at a word boundary. Nil when empty.
    static func clean(_ text: String, factNumbers: [Double]) -> String? {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let kept = sentences(collapsed).filter { sentence in
            numbers(in: sentence).allSatisfy { claim in factNumbers.contains { matches(claim, $0) } }
        }
        var result = kept.joined(separator: " ")
        if result.count > maximumReasonLength {
            let prefix = String(result.prefix(maximumReasonLength))
            result = prefix.lastIndex(of: " ").map { String(prefix[..<$0]) } ?? prefix
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    /// A claim matches a fact when it is the fact's value, or the fact rounded to one decimal or to a whole number,
    /// the way a person would say "about 1.2 m" for 1.23 m.
    static func matches(_ claim: Double, _ fact: Double) -> Bool {
        let tolerance = 0.0005
        return abs(claim - fact) < tolerance
            || abs(claim - (fact * 10).rounded() / 10) < tolerance
            || abs(claim - fact.rounded()) < tolerance
    }

    /// Splits after ".", "!" or "?" followed by a space, so decimals such as 1.23 stay whole.
    private static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previous: Character?
        for character in text {
            if character == " ", let previous, ".!?".contains(previous) {
                result.append(current)
                current = ""
            } else {
                current.append(character)
            }
            previous = character
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Numbers written with digits. Labels such as C1, F3, or V2 are names, not numeric claims, and are skipped.
    static func numbers(in text: String) -> [Double] {
        var values: [Double] = []
        var token = ""
        func flush() {
            defer { token = "" }
            guard let first = token.first, first.isNumber else { return }
            let trimmed = token.hasSuffix(".") ? String(token.dropLast()) : token
            if let value = Double(trimmed) { values.append(value) }
        }
        var previous: Character?
        for character in text {
            if character.isNumber || (character == "." && !token.isEmpty && token.first?.isNumber == true) {
                if token.isEmpty, let previous, previous.isLetter {
                    // Part of a label like "C12": consume it without recording.
                    token = "L"
                }
                token.append(character)
            } else {
                flush()
            }
            previous = character
        }
        flush()
        return values
    }
}
