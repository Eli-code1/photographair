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
                                steps: [CO2SessionText.nextStopWheneverYouLike, CO2SessionText.nextMarkWhenYouLeft, "Tap Stop by \(date) at the latest so nothing's lost."])
        case .needsEmptyRoom:
            // Build 84: an occupied room's CO2 can't give the air exchange, however much it moved.
            return CO2NextSteps(runningFor: runningFor, lead: CO2SessionText.coachNeedsEmptyRoom,
                                steps: [CO2SessionText.nextLeaveTheSensor, CO2SessionText.nextKeepTheDoorClosed, CO2SessionText.nextLeaveTheRoom, CO2SessionText.nextMarkWhenYouLeft, "Come back by \(date) to tap Stop."])
        case .fallUnderWay:
            return CO2NextSteps(runningFor: runningFor, lead: CO2SessionText.coachFallUnderWay,
                                steps: [CO2SessionText.nextLeaveTheSensor, CO2SessionText.nextKeepTheDoorClosed, CO2SessionText.nextKeepItEmpty, CO2SessionText.nextMarkWhenYouLeft, "Come back by \(date) to tap Stop."])
        case .fallNeedsALittleLonger:
            return CO2NextSteps(runningFor: runningFor, lead: CO2SessionText.coachFallNeedsALittleLonger,
                                steps: [CO2SessionText.nextLeaveTheSensor, CO2SessionText.nextKeepTheDoorClosed, CO2SessionText.nextKeepItEmptyALittleLonger, CO2SessionText.nextMarkWhenYouLeft, "Come back by \(date) to tap Stop."])
        case .needsScan:
            return CO2NextSteps(runningFor: runningFor, lead: nil, steps: [CO2SessionText.nextLeaveTheSensor, CO2SessionText.nextKeepTheDoorClosed, "Come back by \(date) to tap Stop."], note: CO2SessionText.coachNeedsScan)
        case .tooSoon:
            var steps = [CO2SessionText.nextLeaveTheSensor, CO2SessionText.nextKeepTheDoorClosed]
            if run < CO2AirRules.promisedMinutes { steps.append(CO2SessionText.nextLetItRun) }
            steps.append("Come back by \(date) to tap Stop.")
            return CO2NextSteps(runningFor: runningFor, lead: nil, steps: steps)
        }
    }
}

extension CO2SessionText {
    public static let nextStepsHeading = "Next steps:"
    public static let nextLeaveTheSensor = "Leave the sensor where it is."
    /// Build 85: with the door open the room and the hall are one space, so the fall is slow and the room's size is wrong.
    public static let nextKeepTheDoorClosed = "Keep the door closed for the whole reading, so the room's air doesn't spread into the rest of the house."
    /// b87 fix round 1 (S3): the answer needs a fall in an emptied room, not people coming and going.
    public static let nextLetItRun = "Let it run with people in the room as usual, then leave it empty for about \(CO2ReadingCoach.emptyRoomHours) hours before you stop."
    /// Build 84: the steps when CO2 hasn't fallen in an empty room. The hours come from the method (`CO2ReadingCoach`).
    public static let nextLeaveTheRoom = "Leave the room for about \(CO2ReadingCoach.emptyRoomHours) hours, and close the door behind you."
    public static let nextKeepItEmpty = "Keep the room empty for about \(CO2ReadingCoach.emptyRoomHours) hours from when you left."
    public static let nextKeepItEmptyALittleLonger = "Keep the room empty a little longer."
    /// Names the form's real controls: the fall question's answer and the row button.
    /// The form asks "What happened?" about the fall the look used (`CO2ReadingCoach.fallToAsk`), so the answer lands there.
    public static let nextMarkWhenYouLeft = "When you stop, tap \(fallEveryoneLeft) when the app asks what happened, or \(addPeopleChange), so the app knows when you left."
    /// b87 fix round 1 (S4): the look can't know the room emptied (a window makes the same fall), so it says "if".
    public static let nextEnough = "If everyone had left when CO2 fell, there's enough for the air exchange."
    public static let nextStopWheneverYouLike = "Tap Stop whenever you like (a longer reading still helps)."
    public static let nextStopSoon = "Tap Stop soon so nothing's lost."
    public static let nextLostSome = "The sensor has already lost some of the earliest minutes."
    public static let nextStopToKeepTheRest = "Tap Stop soon to keep the rest."

}
