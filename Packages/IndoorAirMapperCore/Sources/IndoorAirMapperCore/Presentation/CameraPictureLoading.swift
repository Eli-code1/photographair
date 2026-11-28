import Foundation

/// Task 137: whether a camera screen shows its small spinner because its picture is still black.
///
/// From the owner's iPad on 2026-11-28 (build 103): the CO2 sensor's camera screen read 0.000 in
/// its first three ticks while frames arrived, then the app drew its own picture
/// (`OwnCameraPicture`), so the screen was black for about three seconds as it opened. The owner
/// asked for a spinner while it is black, so he knows the camera is coming.
///
/// The spinner shows from the opening (after a short moment, so a picture that is there at once
/// never flashes one) until the picture really shows: a reading of RealityKit's picture at or above
/// the watch's line (`CameraPictureWatch.blackBelow`), or a frame drawn by the app's own picture.
/// It comes back when RealityKit's picture reads black again, or when what the user sees of the own
/// picture reads black while frames don't arrive. The own picture holds the last frame it drew, so
/// with frames arriving a black own picture is what the camera itself sees (a covered lens), and a
/// spinner there would never end.
///
/// The spinner never says how the picture is made; it has no text.
public struct CameraPictureLoading: Equatable, Sendable {
    /// No spinner in the first moment: an opening whose picture is there at once shows none.
    public static let secondsBeforeShowing: Double = 0.3
    /// While the picture doesn't show, the screen reads it this often (quicker than the watch's
    /// ticks), so the spinner goes soon after the picture comes. Readings stop once it shows.
    public static let secondsBetweenReadings: Double = 0.2

    /// True once the picture really shows, false while it is black or not known yet.
    public private(set) var pictureShows = false
    private var ownPictureDraws = false

    public init() {}

    /// Whether the screen should read the picture again soon.
    public var wantsReadings: Bool {
        !pictureShows
    }

    public func showsSpinner(secondsSinceOpen: Double) -> Bool {
        !pictureShows && secondsSinceOpen >= Self.secondsBeforeShowing
    }

    /// A reading of RealityKit's picture (the snapshot of the view). While the app draws its own
    /// picture the snapshot reads black under it and says nothing about what the user sees.
    public mutating func readView(brightness: Double?) {
        guard !ownPictureDraws, let brightness, brightness.isFinite else { return }
        pictureShows = brightness >= CameraPictureWatch.blackBelow
    }

    /// The app's own picture drew a frame of the camera.
    public mutating func ownPictureDrew() {
        ownPictureDraws = true
        pictureShows = true
    }

    /// A reading of what the user sees while the app draws its own picture.
    public mutating func readSeen(brightness: Double?, cameraIsLive: Bool) {
        guard ownPictureDraws, !cameraIsLive, let brightness, brightness.isFinite else { return }
        pictureShows = brightness >= CameraPictureWatch.blackBelow
    }
}
