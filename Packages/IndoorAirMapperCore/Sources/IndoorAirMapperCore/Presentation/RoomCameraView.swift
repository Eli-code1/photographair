import Foundation

/// Who keeps the camera view that the annotation screen shows.
///
/// Measured on an iPad Pro: when the last camera view on the shared session is released, the
/// session stops delivering frames within a second, with no callback. The app then finds
/// "FRAMES STALLED", the position of the iPad in the room has to be confirmed again, and the
/// user is asked to look around although they did nothing. So the view is kept by the session
/// manager for as long as the session holds the room. The annotation screen shows it and
/// gives it back.
///
/// What a screen adds to the view (anchors, gesture recognizers, subscriptions) it removes
/// when it closes. The view lives on and the next screen starts with an empty one.
public enum RoomCameraView {
    public enum Moment: Sendable {
        case scanBegins
        case annotationOpens
        case annotationCloses
        case roomEnds
    }

    public enum Action: String, Equatable, Sendable {
        /// Nothing changes.
        case keep
        case release
        case showKept
        case makeAndKeep
        case makeForThisScreen
    }

    public static func action(at moment: Moment, holdsView: Bool, sessionHoldsARoom: Bool) -> Action {
        switch moment {
        case .annotationOpens:
            guard sessionHoldsARoom else { return .makeForThisScreen }
            return holdsView ? .showKept : .makeAndKeep
        case .annotationCloses:
            return .keep
        case .scanBegins, .roomEnds:
            // A new scan: RoomPlan makes its capture view, and no camera view is alive then.
            // The session is run again by RoomPlan, or switched off with the room.
            return holdsView ? .release : .keep
        }
    }

    /// Measured on an iPad Pro: a camera view that is made while the capture view of the scan
    /// is alive draws black, although the camera delivers a normal picture.
    public static func mayDrawBlack(captureViewIsAlive: Bool) -> Bool {
        captureViewIsAlive
    }

    /// The line for the recording. Nil when nothing changes.
    public static func line(for action: Action, captureViewIsAlive: Bool) -> String? {
        let warning = mayDrawBlack(captureViewIsAlive: captureViewIsAlive)
            ? ", THE CAPTURE VIEW IS STILL ALIVE, the picture may be black" : ""
        switch action {
        case .keep:
            return nil
        case .release:
            return "camera view of the room let go"
        case .showKept:
            return "camera view of the room shown again" + warning
        case .makeAndKeep:
            return "camera view of the room made and kept" + warning
        case .makeForThisScreen:
            return "camera view made for this screen, the session holds no room" + warning
        }
    }
}
