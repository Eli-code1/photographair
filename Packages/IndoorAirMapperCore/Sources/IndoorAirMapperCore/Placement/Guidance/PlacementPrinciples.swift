import Foundation

/// The ten principles of the placement guidance, numbered as in docs/PLACEMENT-GUIDANCE.md.
public enum PlacementPrinciple: Int, Codable, Sendable, CaseIterable {
    case breathingHeight = 1
    case supplyStream = 2
    case towardReturn = 3
    case nearPeople = 4
    case doorsAndWindows = 5
    case wallsAndCorners = 6
    case freeAir = 7
    case otherSources = 8
    case stableAndReachable = 9
    case central = 10

    public var title: String {
        switch self {
        case .breathingHeight: return "Breathing height"
        case .supplyStream: return "Out of the supply air stream"
        case .towardReturn: return "Toward the return"
        case .nearPeople: return "Near people, not on top of them"
        case .doorsAndWindows: return "Away from doors and windows"
        case .wallsAndCorners: return "Away from walls and corners"
        case .freeAir: return "Free air around the intake"
        case .otherSources: return "Away from other sources and samplers"
        case .stableAndReachable: return "Stable and reachable"
        case .central: return "Rather central"
        }
    }
}

/// The plain mark shown next to a principle in "Why here?".
public enum PlacementPrincipleMark: String, Codable, Sendable {
    case fits
    case weak
    case notSuggested
    /// The room lacks what the principle needs. The principle then neither helps nor hurts the spot.
    case notKnown
}

/// One principle applied to one spot.
public struct PlacementPrincipleCheck: Codable, Equatable, Sendable {
    public var principle: PlacementPrinciple
    public var mark: PlacementPrincipleMark
    /// The measured value the principle looked at, in meters, when there is one.
    public var measuredMeters: Double?
    /// The plain sentence for "Why here?".
    public var sentence: String
    /// Share of the principle's weight earned in the ranking (0...1). Internal: never encoded or shown.
    var credit: Double
    /// Words for the one-sentence reason when this principle is among the spot's strongest, for example
    /// "2.6 m from the supply vent". Internal.
    var phrase: String?

    private enum CodingKeys: String, CodingKey {
        case principle, mark, measuredMeters, sentence
    }

    init(_ principle: PlacementPrinciple, _ mark: PlacementPrincipleMark, meters: Double?, sentence: String, credit: Double, phrase: String? = nil) {
        self.principle = principle
        self.mark = mark
        self.measuredMeters = meters
        self.sentence = sentence
        self.credit = credit
        self.phrase = phrase
    }

    /// With `text` false the sentence and phrase are not built. Ranking every spot of a large room needs only the
    /// marks; building thousands of sentences is what made it slow, so they are built for the picked spots only.
    init(
        _ text: Bool, _ principle: PlacementPrinciple, _ mark: PlacementPrincipleMark, meters: Double?,
        sentence: @autoclosure () -> String, credit: Double, phrase: @autoclosure () -> String? = nil
    ) {
        self.init(principle, mark, meters: meters, sentence: text ? sentence() : "", credit: credit, phrase: text ? phrase() : nil)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        principle = try container.decode(PlacementPrinciple.self, forKey: .principle)
        mark = try container.decode(PlacementPrincipleMark.self, forKey: .mark)
        measuredMeters = try container.decodeIfPresent(Double.self, forKey: .measuredMeters)
        sentence = try container.decode(String.self, forKey: .sentence)
        credit = 0
        phrase = nil
    }
}

/// One supply vent as seen from a spot.
struct PlacementSupplyMeasurement: Sendable {
    let label: String
    /// How far its air goes to the spot: straight, or round a wall between (task 143).
    let meters: Double
    /// Angle between the vent's known discharge direction and the line to the spot. Nil when not measured.
    let angleDegrees: Double?
    /// Whether the straight line from the vent to the spot is free of walls and furniture. Nil when not checked.
    let lineClear: Bool?
    /// Task 143: a wall stands between, and `meters` is the way round it.
    var aroundAWall = false
    /// Task 143: the walls close the spot's part of the room off from the vent, so its air doesn't come here.
    var closedOff = false

    /// The vent's name, with "around a wall" when the way goes round one.
    var described: String { aroundAWall ? "\(label) (around a wall)" : label }
}

/// Each principle as a pure function of measured values. All limits come from the guidance table.
enum PlacementPrinciples {
    static func format(_ value: Double) -> String { PlacementGuidanceText.meters(value) }

    // 1
    static func breathingHeight(intakeMeters h: Double, _ g: PlacementGuidance, text: Bool = true) -> PlacementPrincipleCheck {
        let preferred = g.preferredIntakeHeightMeters
        let acceptable = g.acceptableIntakeHeightMeters
        var zone: String { "\(format(preferred.lowerBound)) to \(format(preferred.upperBound)) m" }
        if preferred.contains(h) {
            return .init(text, .breathingHeight, .fits, meters: h, sentence: "The intake is at \(format(h)) m, in the breathing zone of \(zone).", credit: 1, phrase: "at breathing height")
        }
        if acceptable.contains(h) {
            return .init(text, .breathingHeight, .weak, meters: h, sentence: "The intake is at \(format(h)) m, outside the breathing zone of \(zone).", credit: g.weakCredit, phrase: "the intake at \(format(h)) m")
        }
        return .init(text, .breathingHeight, .notSuggested, meters: h, sentence: "The intake would be at \(format(h)) m, outside \(format(acceptable.lowerBound)) to \(format(acceptable.upperBound)) m.", credit: 0)
    }

    // 2
    static func supplyStream(supplies: [PlacementSupplyMeasurement], _ g: PlacementGuidance, text: Bool = true) -> PlacementPrincipleCheck {
        guard let anyOne = supplies.first else {
            return .init(text, .supplyStream, .notKnown, meters: nil, sentence: "No supply vent is marked, so the suggestion leaves out the supply air stream.", credit: 0)
        }
        // Task 143: a supply the walls close off from this part of the room sends it no air.
        guard let nearest = supplies.filter({ !$0.closedOff }).min(by: { $0.meters < $1.meters }) else {
            return .init(text, .supplyStream, .fits, meters: nil, sentence: "\(anyOne.label) is on the other side of a wall from here, so its air doesn't come here directly.", credit: 1)
        }
        if let inStream = supplies.first(where: { isInStream($0, g) }), let angle = inStream.angleDegrees {
            return .init(text, .supplyStream, .notSuggested, meters: inStream.meters,
                         sentence: "It is in the air stream of \(inStream.label): \(format(inStream.meters)) m away, \(Int(angle.rounded())) degrees from its discharge direction, with nothing in between.",
                         credit: 0)
        }
        let d = nearest.meters
        if d < g.supplyNotSuggestedWithinMeters {
            return .init(text, .supplyStream, .notSuggested, meters: d, sentence: "It is \(format(d)) m from \(nearest.described), closer than \(format(g.supplyNotSuggestedWithinMeters)) m.", credit: 0)
        }
        if d < g.supplyPreferredFromMeters {
            return .init(text, .supplyStream, .weak, meters: d, sentence: "It is \(format(d)) m from \(nearest.described), less than the preferred \(format(g.supplyPreferredFromMeters)) m.", credit: g.weakCredit)
        }
        let outOfStream = nearest.angleDegrees != nil
        return .init(text, .supplyStream, .fits, meters: d,
                     sentence: "It is \(format(d)) m from the nearest supply vent, \(nearest.described)\(outOfStream ? ", and out of its air stream" : "").",
                     credit: 1, phrase: "\(format(d)) m from the supply vent\(outOfStream ? " and out of its air stream" : "")")
    }

    static func isInStream(_ supply: PlacementSupplyMeasurement, _ g: PlacementGuidance) -> Bool {
        guard let angle = supply.angleDegrees, supply.lineClear == true else { return false }
        return angle <= g.supplyStreamHalfAngleDegrees && supply.meters <= g.supplyStreamReachMeters
    }

    // 3
    /// Version 6: the strongest reason of the ranking, counted by degree. Air on its way out has passed through the room
    /// and mixed, so it stands for the room; right at the grille the air comes mostly from close by. The marks stay
    /// plain (fits on the return side from 1.0 m to under 4.0 m, weak otherwise); the credit carries the degree.
    /// Task 143: `sinkAroundAWall` when a wall stands between and `nearestSinkMeters` is the way round it;
    /// `sinkClosedOff` when the walls close the spot's part of the room off from every return and exhaust (then
    /// `nearestSinkMeters` is nil and `sinkName` names one of them): the spot is taken as far from where air leaves.
    static func towardReturn(
        nearestSinkMeters: Double?, sinkName: String? = nil, sinkIsExhaust: Bool = false, nearestSupplyMeters: Double?,
        sinkAroundAWall: Bool = false, sinkClosedOff: Bool = false,
        _ g: PlacementGuidance, text: Bool = true
    ) -> PlacementPrincipleCheck {
        if nearestSinkMeters == nil, sinkClosedOff {
            let vent = sinkName ?? (sinkIsExhaust ? "The exhaust" : "The return")
            return .init(text, .towardReturn, .weak, meters: nil,
                         sentence: "\(vent) is on the other side of a wall from here, so the air here doesn't leave the room close by.", credit: g.returnFarCredit)
        }
        guard let r = nearestSinkMeters else {
            return .init(text, .towardReturn, .notKnown, meters: nil, sentence: "No return or exhaust is marked, so the suggestion leaves out the way air leaves the room.", credit: 0)
        }
        let supplySide = nearestSupplyMeters.map { $0 < r } ?? false
        var credit = towardReturnCredit(sinkMeters: r, g)
        if supplySide { credit = min(credit, g.returnSupplySideMaximumCredit) }
        let tooClose = r < g.returnPreferredFromMeters
        let tooFar = r >= g.returnFitsUpToMeters
        let mark: PlacementPrincipleMark = supplySide || tooClose || tooFar ? .weak : .fits
        var sentence: String {
            let vent = sinkName ?? (sinkIsExhaust ? "the nearest exhaust" : "the nearest return")
            var words = "It is \(format(r)) m\(sinkAroundAWall ? " around a wall" : "") from \(vent), where the air leaves the room"
            if let s = nearestSupplyMeters { words += ", and \(format(s)) m from the nearest supply vent" }
            words += "."
            if supplySide {
                words += " It is nearer to a supply vent, so it is on the supply side."
            } else if r < g.returnWeakWithinMeters {
                words += " That is closer than \(format(g.returnWeakWithinMeters)) m to the grille, where the air comes mostly from close by."
            } else if tooClose {
                words += " That is less than the preferred \(format(g.returnPreferredFromMeters)) m."
            } else if tooFar {
                words += " That is \(format(g.returnFitsUpToMeters)) m or farther."
            }
            return words
        }
        // The one-sentence reason names the return first (task 49), unless the spot is on the supply side.
        var phrase: String? { supplySide ? nil : "\(format(r)) m\(sinkAroundAWall ? " around a wall" : "") from the \(sinkIsExhaust ? "exhaust" : "return"), where the air leaves the room" }
        return .init(text, .towardReturn, mark, meters: r, sentence: sentence, credit: credit, phrase: phrase)
    }

    /// Share of the weight by the distance to the nearest return or exhaust alone, before the supply side is looked at.
    static func towardReturnCredit(sinkMeters r: Double, _ g: PlacementGuidance) -> Double {
        if r < g.returnWeakWithinMeters { return g.returnAtGrilleCredit }
        if r < g.returnPreferredFromMeters { return g.returnNearCredit }
        if r <= g.returnFullCreditUpToMeters { return 1 }
        if r >= g.returnFarMeters { return g.returnFarCredit }
        let fraction = (r - g.returnFullCreditUpToMeters) / (g.returnFarMeters - g.returnFullCreditUpToMeters)
        return 1 - fraction * (1 - g.returnFarCredit)
    }

    // 4
    static func nearPeople(nearestSeatMeters: Double?, _ g: PlacementGuidance, text: Bool = true) -> PlacementPrincipleCheck {
        guard let d = nearestSeatMeters else {
            return .init(text, .nearPeople, .notKnown, meters: nil, sentence: "The scan found no seats, so the suggestion leaves out the distance to people.", credit: 0)
        }
        if d < g.seatNotSuggestedWithinMeters {
            return .init(text, .nearPeople, .notSuggested, meters: d, sentence: "The nearest seat is \(format(d)) m away, closer than \(format(g.seatNotSuggestedWithinMeters)) m, so the sampler would be in the way.", credit: 0)
        }
        if d < g.seatPreferredMeters.lowerBound {
            return .init(text, .nearPeople, .weak, meters: d, sentence: "The nearest seat is \(format(d)) m away, closer than the preferred \(format(g.seatPreferredMeters.lowerBound)) m.", credit: g.weakCredit)
        }
        if d > g.seatWeakBeyondMeters {
            return .init(text, .nearPeople, .weak, meters: d, sentence: "The nearest seat is \(format(d)) m away, farther than \(format(g.seatWeakBeyondMeters)) m from where people sit.", credit: g.weakCredit)
        }
        return .init(text, .nearPeople, .fits, meters: d, sentence: "The nearest seat is \(format(d)) m away.", credit: 1, phrase: "\(format(d)) m from the nearest seat")
    }

    // 5
    /// Without names or states: a plain door distance and a window treated as closed.
    static func doorsAndWindows(nearestDoorMeters: Double?, nearestWindowMeters: Double?, _ g: PlacementGuidance, text: Bool = true) -> PlacementPrincipleCheck {
        doorsAndWindows(
            nearestDoor: nearestDoorMeters.map { PlacementOpeningDistance(name: nil, meters: $0, isOpen: nil) },
            nearestOpenWindow: nil,
            nearestClosedWindow: nearestWindowMeters.map { PlacementOpeningDistance(name: nil, meters: $0, isOpen: nil) },
            g, text: text
        )
    }

    /// A door counts whatever its state, because doors get opened. A window that is open or partly open counts like
    /// a door with its own numbers; a closed window, or one nobody marked, is only a weakness when close.
    static func doorsAndWindows(
        nearestDoor: PlacementOpeningDistance?, nearestOpenWindow: PlacementOpeningDistance?, nearestClosedWindow: PlacementOpeningDistance?,
        _ g: PlacementGuidance, text: Bool = true
    ) -> PlacementPrincipleCheck {
        guard nearestDoor != nil || nearestOpenWindow != nil || nearestClosedWindow != nil else {
            return .init(text, .doorsAndWindows, .notKnown, meters: nil, sentence: "No doors or windows were found in the scan, so drafts from them were not considered.", credit: 0)
        }
        var mark = PlacementPrincipleMark.fits
        var sentences: [String] = []
        func add(_ sentence: @autoclosure () -> String) { if text { sentences.append(sentence()) } }
        func worsen(to worse: PlacementPrincipleMark) {
            if worse == .notSuggested || (worse == .weak && mark == .fits) { mark = worse }
        }
        func likeADoor(_ opening: PlacementOpeningDistance, notSuggestedWithin: Double, preferredFrom: Double, fallback: String) {
            let subject = opening.describedDistance(fallback: fallback)
            if opening.meters < notSuggestedWithin {
                worsen(to: .notSuggested)
                add("It is \(subject), closer than \(format(notSuggestedWithin)) m.")
            } else if opening.meters < preferredFrom {
                worsen(to: .weak)
                add("It is \(subject), less than the preferred \(format(preferredFrom)) m.")
            } else {
                add("It is \(subject).")
            }
        }
        if let door = nearestDoor {
            likeADoor(door, notSuggestedWithin: g.doorNotSuggestedWithinMeters, preferredFrom: g.doorPreferredFromMeters, fallback: "the nearest door or opening")
        }
        if let window = nearestOpenWindow {
            likeADoor(window, notSuggestedWithin: g.openWindowNotSuggestedWithinMeters, preferredFrom: g.openWindowPreferredFromMeters, fallback: "the nearest open window")
        }
        if let window = nearestClosedWindow {
            let subject = window.describedDistance(fallback: "the nearest window")
            if window.meters < g.windowPreferredFromMeters {
                worsen(to: .weak)
                add("It is \(subject), less than the preferred \(format(g.windowPreferredFromMeters)) m. Keep it closed while sampling.")
            } else {
                add("It is \(subject).")
            }
        }
        let all = [nearestDoor, nearestOpenWindow, nearestClosedWindow].compactMap { $0 }
        let nearestOne = all.min { $0.meters < $1.meters }
        let credit: Double = mark == .fits ? 1 : (mark == .weak ? g.weakCredit : 0)
        var phrase: String? { nearestOne.map { "\(format($0.meters)) m from \($0.name ?? ($0 == nearestDoor ? "the nearest door" : "the nearest window"))" } }
        return .init(text, .doorsAndWindows, mark, meters: nearestOne?.meters, sentence: sentences.joined(separator: " "), credit: credit, phrase: mark == .fits ? phrase : nil)
    }

    // 6
    static func wallsAndCorners(nearestWallMeters: Double?, wallsWithinCornerDistance: Int, _ g: PlacementGuidance, text: Bool = true) -> PlacementPrincipleCheck {
        guard let d = nearestWallMeters else {
            return .init(text, .wallsAndCorners, .notKnown, meters: nil, sentence: "The scan found no walls, so the suggestion leaves out the distance to walls.", credit: 0)
        }
        if d < g.wallNotSuggestedWithinMeters {
            return .init(text, .wallsAndCorners, .notSuggested, meters: d, sentence: "The nearest wall is \(format(d)) m away, closer than \(format(g.wallNotSuggestedWithinMeters)) m.", credit: 0)
        }
        if d < g.wallPreferredFromMeters {
            return .init(text, .wallsAndCorners, .weak, meters: d, sentence: "The nearest wall is \(format(d)) m away, less than the preferred \(format(g.wallPreferredFromMeters)) m.", credit: g.weakCredit)
        }
        if wallsWithinCornerDistance >= 2 {
            return .init(text, .wallsAndCorners, .weak, meters: d, sentence: "The nearest wall is \(format(d)) m away, and two walls are within \(format(g.cornerWithinMeters)) m, so it is in a corner.", credit: g.weakCredit)
        }
        return .init(text, .wallsAndCorners, .fits, meters: d, sentence: "The nearest wall is \(format(d)) m away.", credit: 1, phrase: "\(format(d)) m from the nearest wall")
    }

    // 7
    static func freeAir(nearestObjectMeters: Double?, overheadGapMeters: Double?, _ g: PlacementGuidance, text: Bool = true) -> PlacementPrincipleCheck {
        if let gap = overheadGapMeters, gap < g.overheadClearanceMeters {
            return .init(text, .freeAir, .notSuggested, meters: gap, sentence: "Something is \(format(gap)) m above the sampler, less than \(format(g.overheadClearanceMeters)) m.", credit: 0)
        }
        if let d = nearestObjectMeters, d < g.intakeClearanceMeters {
            return .init(text, .freeAir, .notSuggested, meters: d, sentence: "Furniture is \(format(d)) m from the intake, closer than \(format(g.intakeClearanceMeters)) m.", credit: 0)
        }
        return .init(text, .freeAir, .fits, meters: nearestObjectMeters, sentence: "No furniture is within \(format(g.intakeClearanceMeters)) m of the intake.", credit: 1)
    }

    // 8
    static func otherSources(nearestSource: (label: String, meters: Double)?, nearestSamplerMeters: Double?, _ g: PlacementGuidance, text: Bool = true) -> PlacementPrincipleCheck {
        if let sampler = nearestSamplerMeters, sampler < g.otherSamplerMinimumMeters {
            return .init(text, .otherSources, .notSuggested, meters: sampler, sentence: "A placed sampler is \(format(sampler)) m away, closer than \(format(g.otherSamplerMinimumMeters)) m.", credit: 0)
        }
        if let source = nearestSource, source.meters < g.sourcePreferredFromMeters {
            return .init(text, .otherSources, .weak, meters: source.meters, sentence: "The \(source.label) is \(format(source.meters)) m away, closer than \(format(g.sourcePreferredFromMeters)) m.", credit: g.weakCredit)
        }
        var parts: [String] = []
        if text, let source = nearestSource { parts.append("The nearest appliance, the \(source.label), is \(format(source.meters)) m away.") }
        if text, let sampler = nearestSamplerMeters { parts.append("The nearest placed sampler is \(format(sampler)) m away.") }
        if text, parts.isEmpty { parts.append("No appliance or other sampler was found in the scan.") }
        var phrase: String? { nearestSamplerMeters.map { "\(format($0)) m from the other sampler" } }
        return .init(text, .otherSources, .fits, meters: [nearestSource?.meters, nearestSamplerMeters].compactMap { $0 }.min(),
                     sentence: parts.joined(separator: " "), credit: 1, phrase: phrase)
    }

    // 9
    static func stableAndReachable(intakeMeters h: Double, onFurniture: Bool, onStand: Bool = true, _ g: PlacementGuidance, text: Bool = true) -> PlacementPrincipleCheck {
        if h > g.maximumReachableIntakeHeightMeters {
            return .init(text, .stableAndReachable, .notSuggested, meters: h, sentence: "The intake would be at \(format(h)) m, above \(format(g.maximumReachableIntakeHeightMeters)) m, out of reach.", credit: 0)
        }
        let stand: String
        if !text {
            stand = ""
        } else if onFurniture {
            stand = "It stands on a level top where the device fits."
        } else if onStand {
            stand = "It stands on the floor with room for a stand's feet, a circle of \(format(g.standFootprintDiameterMeters)) m."
        } else {
            stand = "It stands directly on the floor, without a tripod."
        }
        return .init(text, .stableAndReachable, .fits, meters: nil, sentence: stand + " Check that a power outlet is within reach, because outlets are not in the scan.", credit: 1)
    }

    // 10
    static func central(distanceFromMiddleMeters: Double?, roomRadiusMeters: Double?, text: Bool = true) -> PlacementPrincipleCheck {
        guard let d = distanceFromMiddleMeters, let radius = roomRadiusMeters, radius > 0 else {
            return .init(text, .central, .notKnown, meters: nil, sentence: "The middle of the floor is not known.", credit: 0)
        }
        return .init(text, .central, .fits, meters: d, sentence: "It is \(format(d)) m from the middle of the floor.",
                     credit: min(max(1 - d / radius, 0), 1), phrase: "\(format(d)) m from the middle of the floor")
    }
}

/// Distance from a spot to a door or window, with the name and state the placement read from the current geometry.
struct PlacementOpeningDistance: Equatable, Sendable {
    var name: String?
    var meters: Double
    /// true: open or partly open. false: closed or does not open. nil: nobody said.
    var isOpen: Bool?

    /// "1.4 m from Window 2, which is open", or "1.4 m away from the nearest window" without a name.
    func describedDistance(fallback: String) -> String {
        let distance = PlacementGuidanceText.meters(meters)
        guard let name else { return "\(distance) m from \(fallback)" }
        switch isOpen {
        case true?: return "\(distance) m from \(name), which is open"
        case false?: return "\(distance) m from \(name), which is closed"
        case nil: return "\(distance) m from \(name), which nobody has marked open or closed"
        }
    }
}
