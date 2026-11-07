import Foundation

/// The owner, 2026-11-06: in place of "You can go now", a small "Next steps:" and a bulleted list of what
/// to do. The length of the run is its own line, not a step. When the coach's look says there is enough
/// (`CO2ReadingCoach`, built on `CO2AirRules`, so no new threshold), the steps say so plainly.
public struct CO2NextSteps: Equatable, Sendable {
    /// "Running for 25 min"; nil in the first minute.
    public var runningFor: String?
    /// A calm line above the steps, when there is something to tell first.
    public var lead: String?
    public var steps: [String]
    /// A line under the steps that is not a step.
    public var note: String?

    public static func make(session: CO2Session, now: Date, look: CO2ReadingCoach.Look, timeZone: TimeZone = .current) -> CO2NextSteps {
        let run = max(Int(now.timeIntervalSince(session.startedAt) / 60), 0)
        let runningFor = run > 0 ? "Running for \(CO2SessionText.duration(minutes: run))" : nil
        let cameBack = CO2LogLimit.reminderDate(for: session)
        let lastSafe = CO2LogLimit.lastSafeDate(for: session)
        // Build 84: the reading stops by itself at `lastSafe` (`CO2SensorLimitStop`), so this shows only for the
        // moment before the page's next look.
        guard now < lastSafe else {
            return CO2NextSteps(runningFor: runningFor, lead: CO2SessionText.nextLostSome, steps: [CO2SessionText.nextStopToKeepTheRest])
        }
        guard now < cameBack else {
            return CO2NextSteps(runningFor: runningFor, lead: nil, steps: [CO2SessionText.nextStopSoon],
                                note: CO2SessionText.stopsByItselfNote(at: lastSafe, timeZone: timeZone))
        }
        let date = CO2SessionText.stopDate(cameBack, timeZone: timeZone)
        switch look {
        case .canTry:
            return CO2NextSteps(runningFor: runningFor, lead: CO2SessionText.nextEnough,
                                steps: [CO2SessionText.nextStopWheneverYouLike, "Tap Stop by \(date) at the latest so nothing's lost."])
        case .barelyMoved:
            return CO2NextSteps(runningFor: runningFor, lead: nil, steps: [CO2SessionText.nextLeaveTheSensor, CO2SessionText.nextChangeTheAir, "Come back by \(date) to tap Stop."])
        case .needsScan:
            return CO2NextSteps(runningFor: runningFor, lead: nil, steps: [CO2SessionText.nextLeaveTheSensor, "Come back by \(date) to tap Stop."], note: CO2SessionText.coachNeedsScan)
        case .tooSoon:
            var steps = [CO2SessionText.nextLeaveTheSensor]
            if run < CO2AirRules.promisedMinutes { steps.append(CO2SessionText.nextLetItRun) }
            steps.append("Come back by \(date) to tap Stop.")
            return CO2NextSteps(runningFor: runningFor, lead: nil, steps: steps)
        }
    }
}

extension CO2SessionText {
    public static let nextStepsHeading = "Next steps:"
    public static let nextLeaveTheSensor = "Leave the sensor where it is."
    public static let nextLetItRun = "Let it run \(CO2AirRules.promisedMinutes) minutes or more, ideally with people coming or going."
    public static let nextChangeTheAir = "Have someone come in or leave, so CO2 changes more."
    public static let nextEnough = "You have enough readings for a good estimate."
    public static let nextStopWheneverYouLike = "Tap Stop whenever you like (a longer reading still helps)."
    public static let nextStopSoon = "Tap Stop soon so nothing's lost."
    public static let nextLostSome = "The sensor has already lost some of the earliest minutes."
    public static let nextStopToKeepTheRest = "Tap Stop soon to keep the rest."

}
