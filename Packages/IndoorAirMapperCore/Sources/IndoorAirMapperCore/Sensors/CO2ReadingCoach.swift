import Foundation

/// The owner's request: the fresh air fit often refused after the reading ended, too late to do
/// anything. So the running page takes a quick look at the kept minutes, by the fit's own rules for
/// length, readings and swing. It's only a look: it doesn't run the fit and doesn't know who's in the
/// room, so a passing look doesn't promise a number, and nothing on screen says it does.
public enum CO2ReadingCoach {
    public enum Look: Equatable, Sendable {
        /// Not enough kept minutes yet, so there's nothing to act on.
        case tooSoon
        /// Long enough, and CO2 has moved less than the fit needs: someone can still act.
        case barelyMoved
        /// Long enough, and CO2 has moved as much as the fit needs.
        case canTry
    }

    /// A running reading knows of no change of air yet, as the rule says.
    public static func look(minutes: [CO2SessionMinute]) -> Look {
        switch CO2AirRules.readingRefusal(CO2AirRules.keptReadings(minutes)) {
        case nil: return .canTry
        case .tooLittleChange: return .barelyMoved
        case .tooFewReadings, .noRoomSize, .noPeople: return .tooSoon
        }
    }
}
