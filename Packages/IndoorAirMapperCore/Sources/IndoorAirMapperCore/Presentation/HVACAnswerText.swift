import Foundation

/// Texts about what the app learned from the user's answers (Task 33). Never a number of points
/// or a percent: counts of answers only.
public enum HVACAnswerText {
    public static let settingsTitle = "What the app learned from your answers"
    public static let settingsIntro = "When you confirm or reject a vent the app offered, or add a vent it missed, the app keeps your answer on this iPad. After enough answers it offers things like the ones you confirmed more readily, and things like the ones you rejected less readily."
    public static let rejectedBeforeNote = "Rejected before"
    public static let bringBack = "Bring Back"
    public static let forgetButton = "Forget What Was Learned"
    public static let forgetQuestion = "Forget what was learned?"
    public static let forgetMessage = "The app stops using your answers so far. They stay on this iPad and in exports, and new answers count from now on."
    public static let forgetConfirm = "Forget"
    public static let noAnswers = "No answers yet."
    public static let answersSection = "Your answers"
    public static let factorsSection = "What the answers do"
    public static let missedSection = "Vents you added that the app had seen"
    public static let noMissed = "None so far."
    public static let recordFailed = "An answer about a vent could not be kept for learning. Your project is still saved."

    public static func count(_ outcome: HVACAnswerOutcome) -> String {
        switch outcome {
        case .confirmed: return "Confirmed"
        case .rejected: return "Rejected"
        case .addedByHand: return "Added by hand"
        case .rejectionTakenBack: return "Rejections taken back"
        }
    }

    /// Task 33b, Settings.
    public static func takenOver(_ count: Int) -> String {
        count == 1
            ? "1 answer was taken over from before this version of the app."
            : "\(count) answers were taken over from before this version of the app."
    }

    public static func forgottenSince(_ date: Date) -> String {
        "Answers before \(date.formatted(date: .abbreviated, time: .shortened)) are not used."
    }

    /// "on the ceiling", "smaller than 15 cm", ...
    public static func place(_ value: HVACAnswerFactorValue) -> String {
        switch value {
        case .surface(let surface):
            switch surface {
            case .ceiling: return "on the ceiling"
            case .upperWall: return "high on a wall"
            case .lowerWall: return "low on a wall"
            case .floor: return "on the floor"
            case .furnitureHeightSurface: return "at furniture height"
            case .unknown: return "at a place that was not known"
            }
        case .size(let size):
            switch size {
            case .small: return "smaller than 15 cm"
            case .medium: return "between 15 and 60 cm"
            case .large: return "larger than 60 cm"
            }
        case .grille(let grille):
            switch grille {
            case .grille: return "with a grille pattern"
            case .noGrille: return "without a grille pattern"
            case .unknown: return "where no grille pattern could be checked"
            }
        }
    }

    /// "4 of your 5 answers about things on the floor were vents."
    public static func reason(_ summary: HVACAnswerValueSummary) -> String {
        let verb = summary.vents == 1 ? "was a vent" : "were vents"
        let answers = summary.answers == 1 ? "answer" : "answers"
        return "\(summary.vents) of your \(summary.answers) \(answers) about things \(place(summary.value)) \(verb)."
    }

    /// What a value does, never in points.
    public static func effect(_ summary: HVACAnswerValueSummary, modelIsActive answerCount: Int) -> String {
        if answerCount < HVACAnswerLearningConstants.minimumAnswers {
            return "No effect yet, \(answerCount) of \(HVACAnswerLearningConstants.minimumAnswers) answers needed"
        }
        if summary.answers < HVACAnswerLearningConstants.minimumAnswersPerValue {
            return "No effect yet, \(summary.answers) \(summary.answers == 1 ? "answer" : "answers")"
        }
        if summary.points > 0 { return "Makes it more likely" }
        if summary.points < 0 { return "Makes it less likely" }
        return "No effect"
    }

    public static func hiddenReason(_ reason: HVACAnswerHiddenReason) -> String {
        switch reason {
        case .tooFewSightings: return "Seen too few times"
        case .scoredLow: return "Scored low"
        case .tooSmall: return "Too small"
        case .rejectedBefore: return "Rejected before"
        case .wasOffered: return "Offered, placed by hand anyway"
        case .neverSeen: return "Never seen"
        }
    }
}
