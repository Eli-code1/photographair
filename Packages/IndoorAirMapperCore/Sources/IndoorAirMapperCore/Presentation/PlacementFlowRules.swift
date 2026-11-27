import Foundation

// Task 120: the placement flow audit of build 100 (audit-placement-flow.md). The camera screen says one steady thing
// at a time, says what to do, and never says something that isn't happening.

/// Audit S1: build 100's position check line changed eight times in 13 s ("Point the iPad at the floor", "Checking the
/// walls", "Look around slowly", and back), as the check asked for one thing, then nothing, then the other. A person
/// can't follow two alternating requests. Now each line shows for at least `holdSeconds`; "Checking the walls" doesn't
/// come back once the check has asked for something; and once it has asked for both the floor and the walls, the
/// line asks for both and stays until the check ends.
public struct PositionCheckLine: Equatable, Sendable {
    public static let holdSeconds: TimeInterval = 2.5
    /// The one line once the check has asked for both.
    public static let wallsAndFloor = "Look around slowly at the walls and the floor"

    private enum Line: Equatable, Sendable {
        /// The source's own line (on the iPad "Checking the walls").
        case source, floor, walls, wallsAndFloor
        /// Task 118: the ask for the wall on the other side, in the way it is put now.
        case ask(WorldFrameTexts.Request)

        var text: String? {
            switch self {
            case .source: return nil
            case .floor: return WorldFrameTexts.pointAtTheFloor
            case .walls: return WorldFrameTexts.lookAroundSlowly
            case .wallsAndFloor: return PositionCheckLine.wallsAndFloor
            case .ask(let request): return WorldFrameTexts.verifyingMessage(asking: request)
            }
        }
    }

    /// While `observe` says nil, the source's own line, except a request of its own: that waits for the hold too, so
    /// the plain "Checking the walls" stands in for it.
    public static func sourceLine(_ line: String) -> String {
        let asks = [WorldFrameTexts.Request.toSeeTheWallBehind, .toSeeTheWallOnTheLeft, .toSeeTheWallOnTheRight, .toSeeTheWallAcross, .toHoldOnThatWall]
            .map { WorldFrameTexts.verifyingMessage(asking: $0) }
        return line == WorldFrameTexts.pointAtTheFloor || line == WorldFrameTexts.lookAroundSlowly || asks.contains(line)
            ? WorldFrameTexts.checkingTheWalls : line
    }

    private var shown: Line?
    private var shownSince: TimeInterval = 0
    private var askedForTheFloor = false
    private var askedForTheWalls = false
    private var shownAskNumber = 0

    public init() {}

    /// One look, four times a second. `isChecking`: the check (or its quiet retries) runs; `request`: what it needs to
    /// see now. Returns the line to show, nil for the source's own line (and for nothing while no check runs).
    @discardableResult
    ///
    /// Task 118 fourth review m3: `askNumber` counts the asks for the wall on the other side; a new one shows at once.
    public mutating func observe(isChecking: Bool, request: WorldFrameTexts.Request?, askNumber: Int = 0, at time: TimeInterval) -> String? {
        guard isChecking else {
            self = PositionCheckLine()
            return nil
        }
        switch request {
        case .forTheFloor: askedForTheFloor = true
        case .toLookAround: askedForTheWalls = true
        case .toSeeTheWallBehind, .toSeeTheWallOnTheLeft, .toSeeTheWallOnTheRight, .toSeeTheWallAcross, .toHoldOnThatWall, nil: break
        }
        var wanted: Line
        switch (askedForTheFloor, askedForTheWalls) {
        case (true, true): wanted = .wallsAndFloor
        case (true, false): wanted = .floor
        case (false, true): wanted = .walls
        case (false, false): wanted = .source
        }
        // Task 118: the ask for the wall on the other side takes the line while it lasts, under the same hold.
        if let request, request.isTheAskForTheOtherWall { wanted = .ask(request) }
        // Review m9: the first request leaves the neutral line at once; the hold is only between requests. Task 118 third
        // review S1: the ask for the wall on the other side shows at once (its 6 s count from then) and leaves at once;
        // only a new direction within it waits for the hold.
        let isAsk: (Line?) -> Bool = { if case .ask = $0 { return true } else { return false } }
        let entersOrLeavesTheAsk = isAsk(wanted) != isAsk(shown) || (isAsk(wanted) && askNumber != shownAskNumber)
        if isAsk(wanted) { shownAskNumber = askNumber }
        if shown == nil || shown == .source || entersOrLeavesTheAsk || (wanted != shown && time - shownSince >= Self.holdSeconds - 1e-9) {
            shown = wanted
            shownSince = time
        }
        return shown?.text
    }
}

/// Audit S2: after a lock or an app switch the banner stacked a calm line and an alarming one ("Look around slowly at
/// the walls and the floor..." over "The iPad lost its place in the room..."). One line at a time: the line about the
/// room's place first, then what blocks placing, then the iPad's own trouble, worded as what to do.
public enum AnnotateStatusLine {
    public static func line(frameLine: String?, blockLine: String?, trackingLine: String?) -> String? {
        if let frameLine { return frameLine }
        if let blockLine { return blockLine }
        guard let trackingLine else { return nil }
        return trackingLine == PositionSensingAdvice.placeLost ? PositionSensingAdvice.placeLostOnCamera : trackingLine
    }
}

/// Audit S3: the CO2 panel said "Finding the best spot" during the position check (while the banner said "Point the
/// iPad at the floor") and for up to 10 s after placing opened, while the arrows and the pin already led across the
/// floor. The real reason the green isn't drawn then is that the iPad hasn't looked at the table from close enough.
public enum CO2PlacingHint {
    /// Review m3: the spot may be on a shelf or a counter, and (m2) it is "the green spot" everywhere.
    public static let holdOverTheSpot = "Hold the iPad over the green spot for a moment"

    /// The panel's line. `isPositionChecked`: the iPad's place is confirmed (no line before, the banner speaks);
    /// `guideHint`, `stage`: the guide's own line and stage, nil while the spots are still worked out; `greenIsShown`:
    /// the green under the spot is drawn.
    public static func hint(isPositionChecked: Bool, guideHint: String?, stage: CO2GuidePhase.Stage?, greenIsShown: Bool) -> String? {
        guard isPositionChecked else { return nil }
        guard let guideHint else { return CO2GuideText.findingSpot }
        guard guideHint == CO2GuideText.findingSpot, !greenIsShown, let stage else { return guideHint }
        switch stage {
        // Review m2: the same line as once the green is drawn, so it doesn't change mid-walk.
        case .far: return CO2GuideText.goToSpot
        case .close, .onGreen, .offGreen: return holdOverTheSpot
        }
    }
}

/// Audit S7: nothing helped in a dim room. Light is the one thing a person can change, so while the room is searched
/// for or the position is checked, a room that stays dim for `holdSeconds` gets one calm suggestion, said at that
/// moment. It goes when the wait ends or the lights come on, and isn't said again on the visit.
public struct DimLightWatch: Equatable, Sendable {
    /// ARKit's light estimate is about 1,000 in a well lit room; under this the room is dim.
    public static let dimLumens: Float = 300
    /// At this the lights are on again.
    public static let brightLumens: Float = 500
    public static let holdSeconds: TimeInterval = 2
    public static let text = "Turn on more lights if you can, so the iPad sees the room better."

    public private(set) var isShowing = false
    private var hasShown = false
    private var dimSince: TimeInterval?

    public init() {}

    /// `lumens`: the light estimate of the newest camera picture, nil without one. `isWaiting`: the room is searched
    /// for or the position check runs. `isOnScreen`: a banner that carries the line shows (review S2: the visit's one
    /// suggestion counts as said only once it was on screen). Returns whether the suggestion shows now.
    @discardableResult
    public mutating func observe(lumens: Float?, isWaiting: Bool, isOnScreen: Bool = true, at time: TimeInterval) -> Bool {
        guard isWaiting else {
            isShowing = false
            dimSince = nil
            return false
        }
        if isShowing {
            if let lumens, lumens >= Self.brightLumens {
                isShowing = false
                dimSince = nil
                return false
            }
            guard isOnScreen else { return false }
            hasShown = true
            return true
        }
        guard !hasShown, let lumens, lumens < Self.dimLumens else {
            dimSince = nil
            return false
        }
        let since = dimSince ?? time
        dimSince = since
        guard time - since >= Self.holdSeconds - 1e-9 else { return false }
        isShowing = true
        guard isOnScreen else { return false }
        hasShown = true
        return true
    }
}

/// Audit S8: the tapped corners left no mark, so a tap that landed on a skirting board or a chair leg went unnoticed.
/// A small ring on the floor at each tapped corner, until the room is set or the taps are refused.
public enum CornerTapMarks {
    /// Review m1: `cornersMovedTheOrigin`: the corners fit and moved the origin, so the taps' numbers no longer hold.
    public static func shown(phase: CornerLineUpPhase, first: SIMD3<Float>?, second: SIMD3<Float>?,
                             cornersMovedTheOrigin: Bool = false) -> [SIMD3<Float>] {
        guard !cornersMovedTheOrigin else { return [] }
        switch phase {
        case .secondCorner: return [first].compactMap { $0 }
        case .liningUp: return [first, second].compactMap { $0 }
        case .gettingReady, .firstCorner, .refused, .checkFailed: return []
        }
    }
}

/// Audit m7: after three failed checks on a visit that came back with the saved map, the person had to close the
/// screen and open it again. The same restart is a button now.
public enum ComeBackGivenUp {
    public static let buttonTitle = "Find the Room Again"
    public static let line = "The iPad couldn't confirm its place on this visit. Tap Find the Room Again, or place in Review in 3D."

    /// Only on a visit that came back with the saved map (right after a scan there's none to find the room with), and
    /// not while placing the CO2 sensor (its sheet takes over).
    public static func offersFindTheRoomAgain(hasGivenUp: Bool, cameBackFromTheSavedMap: Bool, isPlacingCO2Sensor: Bool) -> Bool {
        hasGivenUp && cameBackFromTheSavedMap && !isPlacingCO2Sensor
    }

    /// The given up line, named for the button when it shows. Review m8: it names every way out on screen, the saved
    /// map offer's scan button too (`scanButtonTitle`), whose own line then stays away.
    public static func line(for frameLine: String, offersFindTheRoomAgain: Bool, scanButtonTitle: String? = nil) -> String {
        guard offersFindTheRoomAgain, frameLine == WorldFrameTexts.givenUpMessage else { return frameLine }
        guard let scanButtonTitle else { return line }
        return "The iPad couldn't confirm its place on this visit. Tap Find the Room Again, place in Review in 3D, or tap \(scanButtonTitle)."
    }

    /// Review m8: with Find the Room Again on screen the given up line names the scan button, so the saved map offer's
    /// own line stays away and nothing is stacked.
    public static func showsTheSavedMapLine(offersFindTheRoomAgain: Bool) -> Bool {
        !offersFindTheRoomAgain
    }
}

extension AimWatch {
    /// Audit S11: while placing the CO2 sensor, "Step back a little..." showed while walking with the arrows (nothing
    /// is judged far away) and while the sensor stood on the spot, where Place Here works without an aim.
    public static func watches(isPlacingCO2Sensor: Bool, guideJudgesTheAim: Bool, sensorStandsOnTheSpot: Bool) -> Bool {
        guard isPlacingCO2Sensor else { return true }
        return guideJudgesTheAim && !sensorStandsOnTheSpot
    }
}

extension AnnotateToolbarPolicy {
    /// Audit m3: while the CO2 sensor's panel shows, its Cancel closes the screen, so Done and the counts of samplers,
    /// vents and pictures (which aren't about the sensor) stay away. Done is the way out while there's no panel.
    public static func showsDoneAndCounts(isPlacingCO2Sensor: Bool, panelShows: Bool) -> Bool {
        !(isPlacingCO2Sensor && panelShows)
    }
}
