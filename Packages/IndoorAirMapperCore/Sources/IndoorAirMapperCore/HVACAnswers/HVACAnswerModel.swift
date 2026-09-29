import Foundation

/// Every number of what the app learns from the answers (Task 33), in one place.
public enum HVACAnswerLearningConstants {
    /// Made-up answers at the overall share of vents added to every value, so a value with few
    /// answers moves little.
    public static let priorAnswers: Double = 4
    /// Points per unit of natural logarithm of the odds ratio.
    public static let pointsPerLogOdds: Double = 10
    /// At most this many points up or down per factor.
    public static let maximumFactorPoints = 15
    /// At most this many points up or down in all.
    public static let maximumTotalPoints = 30
    /// Nothing is adjusted before there are this many answers in all.
    public static let minimumAnswers = 8
    /// A value of a factor adjusts only with this many answers of its own.
    public static let minimumAnswersPerValue = 3
    /// Size classes by the longer side: under this is small.
    public static let smallSideLimitMeters: Double = 0.15
    /// Over this is large.
    public static let largeSideLimitMeters: Double = 0.60
    /// A grille score from this value on counts as "grille pattern".
    public static let grilleScoreThreshold: Double = 0.5
    /// A vent added by hand takes the values of the nearest candidate within this distance.
    public static let handAddedMatchRadiusMeters: Float = 0.5
    /// A candidate this close to a rejected one or to a saved vent of the room is the same thing.
    public static let roomMemoryRadiusMeters: Float = 0.3
    /// ... when it also faces within this angle of the rejected one.
    public static let roomMemoryFacingDegrees: Float = 30
    /// Task 33b: at most this many seen-but-not-shown candidates are kept per room, the most
    /// recently seen first, so a long noisy scan cannot grow the room's candidates file without limit.
    public static let maximumUnshownCandidatesKept = 200
}

/// The things about a candidate the answers are grouped by.
public enum HVACAnswerFactor: String, Sendable, CaseIterable {
    case surface, size, grille
}

public enum HVACAnswerSizeClass: String, Sendable, CaseIterable {
    case small, medium, large

    public init?(longerSideMeters: Double?) {
        guard let side = longerSideMeters, side.isFinite, side > 0 else { return nil }
        if side < HVACAnswerLearningConstants.smallSideLimitMeters {
            self = .small
        } else if side <= HVACAnswerLearningConstants.largeSideLimitMeters {
            self = .medium
        } else {
            self = .large
        }
    }
}

public enum HVACAnswerGrilleClass: String, Sendable, CaseIterable {
    case grille, noGrille, unknown

    public init(grilleScore: Double?) {
        guard let score = grilleScore, score.isFinite else {
            self = .unknown
            return
        }
        self = score >= HVACAnswerLearningConstants.grilleScoreThreshold ? .grille : .noGrille
    }
}

/// The value a thing has for one factor. Nil size: the size is not known, and the thing is left
/// out of the size factor.
public enum HVACAnswerFactorValue: Hashable, Sendable {
    case surface(HVACSurfaceContext)
    case size(HVACAnswerSizeClass)
    case grille(HVACAnswerGrilleClass)

    public var factor: HVACAnswerFactor {
        switch self {
        case .surface: return .surface
        case .size: return .size
        case .grille: return .grille
        }
    }
}

/// One value of a factor as the answers show it.
public struct HVACAnswerValueSummary: Equatable, Sendable {
    public var value: HVACAnswerFactorValue
    public var answers: Int
    public var vents: Int
    /// 0 while the value has too few answers of its own, or while the model is not active.
    public var points: Int
}

/// What the app learned from the counted answers: an adjustment of a candidate's score by its
/// surface, size class, and grille pattern (Task 33). Pure, in the package, and tested. With no
/// answers, or fewer than `minimumAnswers`, every adjustment is 0 and scores are as before.
public struct HVACAnswerModel: Sendable, Equatable {
    public let answerCount: Int
    public let ventCount: Int
    private let summaries: [HVACAnswerFactorValue: HVACAnswerValueSummary]
    /// Task 41: the pictures of the answers, for the likeness of a candidate's picture.
    public let likeness: HVACLikeness

    public init(log: HVACAnswerLog) {
        likeness = HVACLikeness(log: log)
        let entries = log.effectiveEntries
        answerCount = entries.count
        let vents = entries.filter { $0.outcome.isVent }.count
        ventCount = vents
        var counts: [HVACAnswerFactorValue: (answers: Int, vents: Int)] = [:]
        for entry in entries {
            for value in Self.values(of: entry.facts) {
                let current = counts[value] ?? (0, 0)
                counts[value] = (current.answers + 1, current.vents + (entry.outcome.isVent ? 1 : 0))
            }
        }
        let active = entries.count >= HVACAnswerLearningConstants.minimumAnswers && vents > 0 && vents < entries.count
        let overall = entries.isEmpty ? 0 : Double(vents) / Double(entries.count)
        var result: [HVACAnswerFactorValue: HVACAnswerValueSummary] = [:]
        for (value, count) in counts {
            let points = active && count.answers >= HVACAnswerLearningConstants.minimumAnswersPerValue
                ? Self.points(answers: count.answers, vents: count.vents, overall: overall)
                : 0
            result[value] = HVACAnswerValueSummary(value: value, answers: count.answers, vents: count.vents, points: points)
        }
        summaries = result
    }

    /// Whether any value adjusts at all.
    public var isActive: Bool {
        summaries.values.contains { $0.points != 0 }
    }

    /// The values the answers have, by factor, in a fixed order.
    public var table: [HVACAnswerValueSummary] {
        summaries.values.sorted { Self.order($0.value) < Self.order($1.value) }
    }

    public func summary(for value: HVACAnswerFactorValue) -> HVACAnswerValueSummary? {
        summaries[value]
    }

    /// Points of one factor for a thing with these values.
    public func factorPoints(_ factor: HVACAnswerFactor, surface: HVACSurfaceContext, longerSide: Double?, grilleScore: Double?) -> Int {
        let values = Self.values(surface: surface, longerSide: longerSide, grilleScore: grilleScore)
        return values.filter { $0.factor == factor }.compactMap { summaries[$0]?.points }.first ?? 0
    }

    /// The whole adjustment, at most `maximumTotalPoints` up or down.
    public func adjustment(surface: HVACSurfaceContext, longerSide: Double?, grilleScore: Double?) -> Int {
        let sum = HVACAnswerFactor.allCases.reduce(0) { $0 + factorPoints($1, surface: surface, longerSide: longerSide, grilleScore: grilleScore) }
        let limit = HVACAnswerLearningConstants.maximumTotalPoints
        return min(limit, max(-limit, sum))
    }

    /// The summaries of the values that adjust this thing, in factor order.
    public func adjustingSummaries(surface: HVACSurfaceContext, longerSide: Double?, grilleScore: Double?) -> [HVACAnswerValueSummary] {
        Self.values(surface: surface, longerSide: longerSide, grilleScore: grilleScore)
            .compactMap { summaries[$0] }
            .filter { $0.points != 0 }
    }

    /// One sentence per factor that adjusts, for the screen.
    public func reasons(surface: HVACSurfaceContext, longerSide: Double?, grilleScore: Double?) -> [String] {
        adjustingSummaries(surface: surface, longerSide: longerSide, grilleScore: grilleScore).map(HVACAnswerText.reason)
    }

    // MARK: - Values and points

    static func values(of facts: HVACAnswerFacts) -> [HVACAnswerFactorValue] {
        values(surface: facts.surfaceContext, longerSide: facts.longerSideMeters, grilleScore: facts.grilleScore)
    }

    static func values(surface: HVACSurfaceContext, longerSide: Double?, grilleScore: Double?) -> [HVACAnswerFactorValue] {
        var values: [HVACAnswerFactorValue] = [.surface(surface)]
        if let size = HVACAnswerSizeClass(longerSideMeters: longerSide) { values.append(.size(size)) }
        values.append(.grille(HVACAnswerGrilleClass(grilleScore: grilleScore)))
        return values
    }

    /// 10 times the natural logarithm of the odds of the smoothed share against the odds of the
    /// overall share, rounded, at most 15 up or down. `overall` is strictly between 0 and 1.
    static func points(answers: Int, vents: Int, overall: Double) -> Int {
        let prior = HVACAnswerLearningConstants.priorAnswers
        let share = (Double(vents) + prior * overall) / (Double(answers) + prior)
        let ratio = (share / (1 - share)) / (overall / (1 - overall))
        guard ratio.isFinite, ratio > 0 else { return 0 }
        let raw = Int((HVACAnswerLearningConstants.pointsPerLogOdds * log(ratio)).rounded())
        let limit = HVACAnswerLearningConstants.maximumFactorPoints
        return min(limit, max(-limit, raw))
    }

    private static func order(_ value: HVACAnswerFactorValue) -> Int {
        switch value {
        case .surface(let surface):
            return [HVACSurfaceContext.ceiling, .upperWall, .lowerWall, .floor, .furnitureHeightSurface, .unknown].firstIndex(of: surface) ?? 9
        case .size(let size):
            return 10 + (HVACAnswerSizeClass.allCases.firstIndex(of: size) ?? 0)
        case .grille(let grille):
            return 20 + (HVACAnswerGrilleClass.allCases.firstIndex(of: grille) ?? 0)
        }
    }
}
