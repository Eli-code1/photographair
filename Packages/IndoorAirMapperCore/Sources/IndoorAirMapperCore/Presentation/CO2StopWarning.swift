import Foundation

/// The owner, 2026-11-06: stopping a reading that can't give the room's fresh air gets a calm word first,
/// saying what would be missed and what would fix it. The rule for "enough" is the coach's own
/// (`CO2ReadingCoach`, built on `CO2AirRules`); nothing new is decided here.
public struct CO2StopWarning: Equatable, Sendable {
    public var title: String
    public var message: String
    public var stopButton: String
    public var keepButton: String

    /// Nil when Stop should simply work: there is enough for an estimate, or the reading has run past the
    /// date to come back by (then stopping soon matters more than anything it could still give).
    public static func make(session: CO2Session, now: Date, look: CO2ReadingCoach.Look) -> CO2StopWarning? {
        guard now < CO2LogLimit.reminderDate(for: session) else { return nil }
        let run = max(Int(now.timeIntervalSince(session.startedAt) / 60), 0)
        let message: String
        switch look {
        case .canTry: return nil
        case .needsScan: message = CO2SessionText.stopWarnNeedsScan
        case .needsEmptyRoom: message = CO2SessionText.stopWarnNeedsEmptyRoom
        case .fallUnderWay: message = CO2SessionText.stopWarnFallUnderWay
        case .fallNeedsALittleLonger: message = CO2SessionText.stopWarnFallNeedsALittleLonger
        case .tooSoon: message = run < CO2AirRules.promisedMinutes ? CO2SessionText.stopWarnTooShort : CO2SessionText.stopWarnTooFew
        }
        return CO2StopWarning(title: CO2SessionText.stopWarnTitle, message: message, stopButton: CO2SessionText.stopAnyway, keepButton: CO2SessionText.keepRunning)
    }

    /// Every text the dialog can show, for the word checks and the message list.
    public static var allTexts: [String] {
        [CO2SessionText.stopWarnTitle, CO2SessionText.stopWarnTooShort, CO2SessionText.stopWarnTooFew, CO2SessionText.stopWarnNeedsEmptyRoom, CO2SessionText.stopWarnFallUnderWay, CO2SessionText.stopWarnFallNeedsALittleLonger,
         CO2SessionText.stopWarnNeedsScan, CO2SessionText.stopAnyway, CO2SessionText.keepRunning]
    }
}

extension CO2SessionText {
    public static let stopWarnTitle = "Stop the reading now?"
    public static let stopWarnTooShort = "There aren't enough readings yet to work out the room's air exchange. Let it run, then close the door and leave the room for about \(CO2ReadingCoach.emptyRoomHours) hours with the sensor running before you stop."
    public static let stopWarnTooFew = "There aren't enough readings yet to work out the room's air exchange. Let it run a little longer, then close the door and leave the room for about \(CO2ReadingCoach.emptyRoomHours) hours with the sensor running before you stop."
    /// Build 84 (the owner, 2026-11-07: "So please then SAY THAT before I let a reading stop").
    public static let stopWarnNeedsEmptyRoom = "CO2 hasn't fallen in an empty room yet, so the app can't work out the air exchange. Close the door and leave the room for about \(CO2ReadingCoach.emptyRoomHours) hours with the sensor running, then stop."
    public static let stopWarnFallNeedsALittleLonger = "CO2 is still falling slowly. If everyone has left, keep the room empty a little longer, then stop, so the app can work out the air exchange."
    public static let stopWarnFallUnderWay = "CO2 is still falling. If everyone has left, keep the room empty for about \(CO2ReadingCoach.emptyRoomHours) hours from when you left, then stop, so the app can work out the air exchange."
    public static let stopWarnNeedsScan = "The app can't work out the room's air exchange without its size. Scan the room first, then start a new reading."
    public static let stopAnyway = "Stop Anyway"
    public static let keepRunning = "Keep Running"
}
