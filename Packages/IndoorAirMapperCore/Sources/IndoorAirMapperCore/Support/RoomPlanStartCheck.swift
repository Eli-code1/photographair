import Foundation

/// Blind round 3, before Finish: what the flight recorder says when the iPad asks RoomPlan to start. Each fact is
/// read back from RoomPlan and UIKit, since a call made is not a call that worked (RoomPlan declares its capture
/// session as possibly missing, the app gave its receiver to that session when the view was still 0 by 0, and the
/// view's camera session was handed in, not checked). No screen shows these: they are for Settings > Diagnostics.
public enum RoomPlanStartCheck {
    public struct Facts: Equatable, Sendable {
        public var sessionExistedWhenMade: Bool
        public var receiverWasSet: Bool
        public var sameSessionAsWhenMade: Bool
        public var usesTheAppsCameraSession: Bool
        public var viewIsInWindow: Bool
        public var viewWidth: Double
        public var viewHeight: Double
        public var appIsActive: Bool

        public init(sessionExistedWhenMade: Bool, receiverWasSet: Bool, sameSessionAsWhenMade: Bool, usesTheAppsCameraSession: Bool,
                    viewIsInWindow: Bool, viewWidth: Double, viewHeight: Double, appIsActive: Bool) {
            self.sessionExistedWhenMade = sessionExistedWhenMade
            self.receiverWasSet = receiverWasSet
            self.sameSessionAsWhenMade = sameSessionAsWhenMade
            self.usesTheAppsCameraSession = usesTheAppsCameraSession
            self.viewIsInWindow = viewIsInWindow
            self.viewWidth = viewWidth
            self.viewHeight = viewHeight
            self.appIsActive = appIsActive
        }
    }

    /// What isn't as the app assumes, in plain words, in a fixed order.
    public static func surprises(_ facts: Facts) -> [String] {
        var found: [String] = []
        if !facts.sessionExistedWhenMade { found.append("no capture session when the view was made") }
        if !facts.receiverWasSet { found.append("the receiver wasn't set on the session") }
        if !facts.sameSessionAsWhenMade { found.append("the capture session changed after the view was made") }
        if !facts.usesTheAppsCameraSession { found.append("RoomPlan runs its own camera session, not the app's") }
        if !facts.viewIsInWindow { found.append("the view isn't in a window") }
        if facts.viewWidth <= 0 || facts.viewHeight <= 0 { found.append("the view has no size") }
        if !facts.appIsActive { found.append("the app isn't active") }
        return found
    }

    public static func line(_ facts: Facts) -> String {
        let size = String(format: "%.0fx%.0f", facts.viewWidth, facts.viewHeight)
        let found = surprises(facts)
        return found.isEmpty
            ? "RoomPlan run requested, all as assumed, view \(size)"
            : "RoomPlan run requested, surprises: \(found.joined(separator: "; ")), view \(size)"
    }
}

public extension RoomPlanStartCheck {
    /// Field, build 107 on iPadOS 27.2.1: the camera session had no configuration, or only the app's plain one, so
    /// RoomPlan's run never reached it. RoomPlan and the app must share one camera session (one frame for the room and
    /// everything placed in it), so a capture session that has another one is handed the app's before its run.
    static func mustHandOverTheAppsCameraSession(_ facts: Facts) -> Bool {
        !facts.usesTheAppsCameraSession
    }

    static func handOverLine(usesTheAppsCameraSessionAfterwards: Bool) -> String {
        usesTheAppsCameraSessionAfterwards
            ? "RoomPlan was given the app's camera session before its run"
            : "RoomPlan was given the app's camera session before its run, but kept its own"
    }

    /// Who has run the camera session, from the name of its configuration's class.
    enum WhoRan: String, Equatable, Sendable {
        case nobody
        case theAppOnly
        case roomPlan
    }

    /// RoomPlan runs the session with its own subclass of ARWorldTrackingConfiguration (measured on iPadOS 26.5);
    /// the app runs the plain class.
    static func whoRan(configurationType: String?) -> WhoRan {
        guard let configurationType else { return .nobody }
        return configurationType == "ARWorldTrackingConfiguration" ? .theAppOnly : .roomPlan
    }

    /// The line of a start that timed out, so one try on an iPad tells the causes apart.
    static func timeoutLine(whoRan: WhoRan) -> String {
        switch whoRan {
        case .nobody: return "RoomPlan never ran the camera session (no configuration)"
        case .theAppOnly: return "RoomPlan never ran the camera session (only the app's own configuration)"
        case .roomPlan: return "RoomPlan ran the camera session but never said it started"
        }
    }
}

/// RoomPlan saying it started doesn't mean the camera gives pictures. This watches the app's camera session from that
/// moment and says once when the first fresh frame came, or once that none came within `limit` (and again when one does).
public struct RoomPlanFirstFrameWatch: Sendable {
    public static let limit: TimeInterval = 5
    private let startedAt: TimeInterval
    private var sawFrame = false
    private var saidNone = false

    public init(startedAt: TimeInterval) {
        self.startedAt = startedAt
    }

    public mutating func observe(hasFreshFrame: Bool, at time: TimeInterval) -> String? {
        guard !sawFrame else { return nil }
        let seconds = String(format: "%.1f", time - startedAt)
        if hasFreshFrame {
            sawFrame = true
            return "first camera frame \(seconds) s after RoomPlan started"
        }
        guard !saidNone, time - startedAt >= Self.limit else { return nil }
        saidNone = true
        return "no camera frame \(seconds) s after RoomPlan started"
    }
}
