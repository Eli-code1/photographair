import Foundation

/// The short texts the user interface shows first: a headline per suggestion, the details behind "Why here?",
/// the room summary, and the notes about what limited the advice.
extension SamplerPlacementText {
    static let scanFirstSummary = "Scan the room first to get suggested placements."
    static let scanFirstNote = "This room has to be scanned before placements can be suggested."
    static let noOutlineNote = "The scan does not show enough of the room's outline to check spots inside it."
    static let ventsSentence = "Mark the room's vents for better suggestions."
    static let headlineMaximumLength = 90

    /// "On the table near the middle of the room, away from the supply vents." Built from where the spot is and
    /// its strongest reason. Shortened, never cut mid-word, when a long category name would push it past the limit.
    static func headline(for suggestion: SamplerPlacementSuggestion) -> String {
        let place = suggestion.requiresStand ? "On a stand" : "On the \(surfaceName(suggestion.supportingObjectCategory))"
        let kinds = suggestion.reasons.map(\.kind)
        let location: String
        if kinds.contains(.nearRoomCenter) {
            location = " near the middle of the room"
        } else if suggestion.requiresStand {
            location = " in the open floor area"
        } else {
            location = ""
        }
        let phrase = kinds.first { $0 != .nearRoomCenter && $0 != .onExistingSurface }.map(headlinePhrase)
        let candidates = [
            place + location + (phrase.map { ", " + $0 } ?? "") + ".",
            place + location + ".",
            place + ".",
        ]
        return candidates.first { $0.count <= headlineMaximumLength } ?? "Suggested spot."
    }

    private static func headlinePhrase(_ kind: PlacementReasonKind) -> String {
        switch kind {
        case .inBreathingZone: return "at breathing height"
        case .awayFromSupplies: return "away from the supply vents"
        case .onPathTowardReturn: return "on the air path toward the return"
        case .clearOfWalls: return "away from the walls"
        case .clearOfDoorsAndWindows: return "away from doors and windows"
        case .addsCoverage: return "apart from the other samplers"
        case .nearRoomCenter: return "near the middle of the room"
        case .onExistingSurface: return "on existing furniture"
        }
    }

    /// Every reason, then every caution, as plain sentences for the "Why here?" view.
    static func details(for suggestion: SamplerPlacementSuggestion) -> [String] {
        suggestion.reasons.map { sentence(for: $0, in: suggestion) } + suggestion.cautions.map(sentence(for:))
    }

    /// One sentence for the whole room (two when the vents still need marking), honest about what was found.
    static func summary(
        suggestions: [SamplerPlacementSuggestion],
        rejections: [PlacementRejectionTally],
        hasAnyVent: Bool,
        usableSurfaceExisted: Bool
    ) -> String {
        guard !suggestions.isEmpty else {
            let main = spotRejections(rejections).first.map { "No spot in this room passed every check, mostly because spots were \(rejectionPhrase($0.kind))." }
            let text = main ?? "No spot in this room passed every check."
            return hasAnyVent ? text : text + " " + ventsSentence
        }
        let main: String
        if suggestions.allSatisfy(\.requiresStand) {
            main = usableSurfaceExisted
                ? "No good spot was found on the furniture. A stand in the open area is suggested."
                : "No usable furniture was scanned, so a stand in the open area is suggested."
        } else if suggestions.count == 1 {
            main = "One suggested spot was found."
        } else {
            main = "\(countWord(suggestions.count)) suggested spots were found, best first."
        }
        return hasAnyVent ? main : main + " " + ventsSentence
    }

    static func notes(
        roomCautions: [PlacementCaution],
        room: PlacementRoom,
        samplerKindKnown: Bool,
        suggestions: [SamplerPlacementSuggestion],
        rejections: [PlacementRejectionTally]
    ) -> [String] {
        var notes = roomCautions.map(sentence(for:))
        if room.footprint == nil { notes.append(noOutlineNote) }
        if !samplerKindKnown { notes.append(sentence(for: .samplerTypeUnknown)) }
        if suggestions.isEmpty {
            notes.append("No spot passed every check.")
            notes += spotRejections(rejections).map { tally in
                tally.count == 1 ? "1 spot was \(rejectionPhrase(tally.kind))." : "\(tally.count) spots were \(rejectionPhrase(tally.kind))."
            }
        }
        return notes
    }

    /// Rejections of candidate spots (not of whole objects), most frequent first, ties in rule order.
    private static func spotRejections(_ rejections: [PlacementRejectionTally]) -> [PlacementRejectionTally] {
        rejections
            .filter { $0.kind != .unsuitableSurface && $0.kind != .surfaceTooSmall && $0.count > 0 }
            .enumerated()
            .sorted { $0.element.count != $1.element.count ? $0.element.count > $1.element.count : $0.offset < $1.offset }
            .map(\.element)
    }

    static func rejectionPhrase(_ kind: PlacementRejectionKind) -> String {
        switch kind {
        case .unsuitableSurface: return "on furniture that cannot hold a sampler"
        case .surfaceTooSmall: return "on a surface too small for a sampler"
        case .outsideRoom: return "outside the scanned room"
        case .heightOutsideAcceptableRange: return "too low or too high for the intake"
        case .tooCloseToSupply: return "too close to a supply vent"
        case .insideSupplyJet: return "in the stream of air from a supply vent"
        case .tooCloseToReturn: return "too close to a return vent"
        case .tooCloseToDoorOrWindow: return "too close to a door or window"
        case .tooCloseToWall: return "too close to a wall"
        case .tooCloseToExistingSampler: return "too close to a placed sampler"
        case .blockedByObject: return "blocked by other furniture"
        }
    }

    private static func countWord(_ count: Int) -> String {
        switch count {
        case 2: return "Two"
        case 3: return "Three"
        case 4: return "Four"
        case 5: return "Five"
        default: return "\(count)"
        }
    }
}
