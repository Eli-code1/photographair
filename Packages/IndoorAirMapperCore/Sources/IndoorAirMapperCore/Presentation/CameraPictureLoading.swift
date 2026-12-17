import Foundation

/// Task 137: whether a camera screen shows its small spinner because its picture is still black.
///
/// From the owner's iPad on 2026-11-28 (build 103): the CO2 sensor's camera screen read 0.000 in
/// its first three ticks while frames arrived, then the app drew its own picture
/// (`OwnCameraPicture`), so the screen was black for about three seconds as it opened. The owner
/// asked for a spinner while it is black, so they know the camera is coming.
///
/// The spinner shows from the opening (after a short moment, so a picture that is there at once
/// never flashes one) until the picture really shows: a reading of RealityKit's picture at or above
/// the watch's line (`CameraPictureWatch.blackBelow`), or a frame drawn by the app's own picture.
///
/// Once the picture has shown, it comes back only after two black readings in a row while frames
/// don't arrive (review 1, Minor 1): one dark reading (a hand over the lens, a very dim room) or a
/// black picture while frames arrive (what the camera itself sees, or the watch's case, where the
/// own picture follows) never brings it back, so it never flickers over a live picture.
///
/// The spinner never says how the picture is made; it has no text.
public struct CameraPictureLoading: Equatable, Sendable {
    /// No spinner in the first moment: an opening whose picture is there at once shows none.
    public static let secondsBeforeShowing: Double = 0.3
    /// Until the picture has shown once, the screen reads it this often (quicker than the watch's
    /// ticks), so the spinner goes soon after the picture comes...
    public static let secondsBetweenReadings: Double = 0.2
    /// ... for this long after the opening (review 1, Minor 3: each reading is a full snapshot) ...
    public static let secondsOfQuickReadings: Double = 3
    /// ... and this often after that.
    public static let secondsBetweenSlowReadings: Double = 0.5
    /// Black readings in a row, while frames don't arrive, that bring the spinner back once the picture has shown.
    public static let blackReadingsToComeBack = 2

    /// When the screen reads the picture next, and whether it reads it then. With frames not arriving (the camera
    /// is off in Split View or the background) it reads nothing: nothing can change until they come, and the watch's
    /// ticks still read. The wait then only lets the first moment pass.
    public struct NextReading: Equatable, Sendable {
        public var afterSeconds: Double
        public var readsPicture: Bool

        public init(afterSeconds: Double, readsPicture: Bool) {
            self.afterSeconds = afterSeconds
            self.readsPicture = readsPicture
        }
    }

    /// True once the picture really shows, false while it is black or not known yet.
    public private(set) var pictureShows = false
    private var hasShown = false
    private var ownPictureDraws = false
    private var blackReadingsWithoutFrames = 0

    public init() {}

    public func showsSpinner(secondsSinceOpen: Double) -> Bool {
        !pictureShows && secondsSinceOpen >= Self.secondsBeforeShowing
    }

    /// Nil once the picture has shown: later the watch's ticks read it.
    public func nextReading(secondsSinceOpen: Double, cameraIsLive: Bool) -> NextReading? {
        guard !hasShown else { return nil }
        let seconds = secondsSinceOpen < Self.secondsOfQuickReadings ? Self.secondsBetweenReadings : Self.secondsBetweenSlowReadings
        return NextReading(afterSeconds: seconds, readsPicture: cameraIsLive)
    }

    /// A reading of RealityKit's picture (the snapshot of the view). While the app draws its own
    /// picture the snapshot reads black under it and says nothing about what the user sees.
    public mutating func readView(brightness: Double?, cameraIsLive: Bool) {
        guard !ownPictureDraws else { return }
        read(brightness: brightness, cameraIsLive: cameraIsLive)
    }

    /// The app's own picture drew a frame of the camera.
    public mutating func ownPictureDrew() {
        ownPictureDraws = true
        show()
    }

    /// A reading of what the user sees while the app draws its own picture. It holds the last frame it drew, so it
    /// reads black with frames arriving only when the camera itself sees black.
    public mutating func readSeen(brightness: Double?, cameraIsLive: Bool) {
        guard ownPictureDraws else { return }
        read(brightness: brightness, cameraIsLive: cameraIsLive)
    }

    private mutating func read(brightness: Double?, cameraIsLive: Bool) {
        guard let brightness, brightness.isFinite else { return }
        if brightness >= CameraPictureWatch.blackBelow {
            show()
            return
        }
        guard hasShown else { return }
        guard !cameraIsLive else {
            blackReadingsWithoutFrames = 0
            return
        }
        blackReadingsWithoutFrames += 1
        if blackReadingsWithoutFrames >= Self.blackReadingsToComeBack { pictureShows = false }
    }

    private mutating func show() {
        pictureShows = true
        hasShown = true
        blackReadingsWithoutFrames = 0
    }
}
