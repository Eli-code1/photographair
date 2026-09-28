import Foundation

/// Turns the model's untrusted answer into something safe to show, or rejects it. Nothing here adds content: it
/// only keeps, trims, or drops what the model said.
enum PlacementAnswerSanitizer {
    struct Sanitized: Equatable, Sendable {
        struct Choice: Equatable, Sendable {
            let candidateID: String
            /// Nil when nothing usable was left: the spot is still the model's choice, shown with its measured facts.
            let reason: String?
        }

        let choices: [Choice]
        let overall: String?
    }

    static let maximumChoices = 3
    static let maximumReasonLength = 160

    /// Nil when no choice survives, which the advisor reports as "no suggestion", never a made-up one.
    static func sanitize(_ answer: PlacementReasonerAnswer, facts: PlacementRoomFacts) -> Sanitized? {
        review(answer, facts: facts).result
    }

    /// The sanitized answer and a plain sentence for everything that was removed, for the diagnostics screen.
    /// Rules: an id must name a listed candidate (case and spaces ignored), a repeated id counts once, at most three
    /// are kept in the model's order. A choice whose reason is removed keeps its spot without a reason, and a reason
    /// that repeats an earlier choice's reason word for word is removed. The content of a reason is never judged. A sentence is dropped when it has
    /// a number that is not a fact of that choice: its own candidate's facts or a room-level fact. Another
    /// candidate's number does not count, so a real number cannot be moved onto the wrong spot. The overall sentence
    /// may use room-level numbers and the numbers of the chosen candidates.
    static func review(_ answer: PlacementReasonerAnswer, facts: PlacementRoomFacts) -> (result: Sanitized?, removals: [String]) {
        let known = Dictionary(facts.candidates.map { ($0.id.uppercased(), $0.id) }, uniquingKeysWith: { first, _ in first })
        let roomNumbers = numbers(in: PlacementFactsText.roomLines(for: facts).joined(separator: "\n"))
        let candidateNumbers = Dictionary(
            facts.candidates.map { ($0.id, numbers(in: $0.lines.joined(separator: "\n"))) },
            uniquingKeysWith: { first, _ in first }
        )
        var removals: [String] = []
        var seen = Set<String>()
        var choices: [Sanitized.Choice] = []
        for choice in answer.choices {
            let trimmed = choice.candidateID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = known[trimmed.uppercased()] else {
                removals.append("\(quotedID(trimmed)) is not one of the listed candidates.")
                continue
            }
            guard !seen.contains(id) else {
                removals.append("\(id) was chosen more than once.")
                continue
            }
            seen.insert(id)
            guard choices.count < maximumChoices else {
                removals.append("\(id) is beyond the first \(maximumChoices) choices.")
                continue
            }
            let allowed = roomNumbers + (candidateNumbers[id] ?? [])
            var reason = clean(choice.reason, factNumbers: allowed, owner: "the reason for \(id)", removals: &removals)
            if let text = reason, let earlier = choices.first(where: { $0.reason == text }) {
                removals.append("The reason for \(id) was the same as for \(earlier.candidateID) and was removed.")
                reason = nil
            }
            choices.append(Sanitized.Choice(candidateID: id, reason: reason))
        }
        let chosenNumbers = choices.flatMap { candidateNumbers[$0.candidateID] ?? [] }
        let overall = clean(answer.overall, factNumbers: roomNumbers + chosenNumbers, owner: "the overall sentence", removals: &removals)
        guard !choices.isEmpty else { return (nil, removals) }
        return (Sanitized(choices: choices, overall: overall), removals)
    }

    /// An id the model made up may be empty or very long; it is shown quoted and shortened.
    private static func quotedID(_ id: String) -> String {
        id.isEmpty ? "An empty id" : String(id.prefix(20))
    }

    static func clean(_ text: String, factNumbers: [Double]) -> String? {
        var ignored: [String] = []
        return clean(text, factNumbers: factNumbers, owner: "", removals: &ignored)
    }

    /// Whitespace collapsed, sentences with unmatched numbers removed, capped at a word boundary. Nil when empty.
    private static func clean(_ text: String, factNumbers: [Double], owner: String, removals: inout [String]) -> String? {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var kept: [String] = []
        for sentence in sentences(collapsed) {
            if numbers(in: sentence).allSatisfy({ claim in factNumbers.contains { matches(claim, $0) } }) {
                kept.append(sentence)
            } else {
                removals.append("Removed from \(owner) (a number not in the facts of that spot or room): \"\(sentence)\"")
            }
        }
        var result = kept.joined(separator: " ")
        if result.count > maximumReasonLength {
            result = shortened(kept)
            removals.append("Shortened \(owner) to fit \(maximumReasonLength) characters.")
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    /// The full sentences that fit the cap. When not even the first fits, it is cut at the last word that fits,
    /// and nothing is added.
    private static func shortened(_ sentences: [String]) -> String {
        var fitting: [String] = []
        for sentence in sentences {
            let candidate = (fitting + [sentence]).joined(separator: " ")
            guard candidate.count <= maximumReasonLength else { break }
            fitting.append(sentence)
        }
        if !fitting.isEmpty { return fitting.joined(separator: " ") }
        let prefix = String((sentences.first ?? "").prefix(maximumReasonLength))
        return prefix.lastIndex(of: " ").map { String(prefix[..<$0]) } ?? prefix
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
