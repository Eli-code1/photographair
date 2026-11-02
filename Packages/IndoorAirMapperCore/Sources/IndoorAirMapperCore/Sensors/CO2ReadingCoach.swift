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
        /// The room has no size, so no arranging of people can give a number.
        case needsScan
    }

    /// A running reading knows of no change of air yet, as the rule says. No size comes first, at any
    /// time: nobody should arrange people for a number they can't get.
    public static func look(minutes: [CO2SessionMinute], volumeCubicMeters: Double?) -> Look {
        switch CO2AirRules.whyNot(minutes: minutes, volumeCubicMeters: volumeCubicMeters) {
        case nil: return .canTry
        case .noRoomSize: return .needsScan
        case .tooLittleChange: return .barelyMoved
        case .tooFewReadings, .noPeople, .airChangesTooClose, .airChangesNotPinned: return .tooSoon
        }
    }
}
