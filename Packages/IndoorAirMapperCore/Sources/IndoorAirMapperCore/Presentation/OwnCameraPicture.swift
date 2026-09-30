import Foundation

/// Which picture the camera view of the annotation screen shows.
///
/// When RealityKit's picture is black while the session delivers frames (`CameraPictureWatch`),
/// the app draws the camera image of the session's frames itself, turned and cut the way the
/// view shows it, so that what is drawn in the room lies on the picture where it belongs.
/// Raycasts, placing, the position check, the vent outline search and the photos read the
/// session and its frames, not the picture, so they do not change. The switch is silent: the
/// user sees a picture, the recording says which one.
///
/// Where RealityKit's picture is fine nothing changes and nothing is drawn twice.
public enum OwnCameraPicture {
    public enum Way: String, CaseIterable, Equatable, Sendable {
        /// The image in a layer under the view, the view with a clear background.
        case layerUnderView
    }

    public enum Source: Equatable, Sendable {
        case realityKit
        case own(Way)

        public var recordName: String {
            switch self {
            case .realityKit: "realityKit"
            case .own(let way): "own.\(way.rawValue)"
            }
        }
    }

    /// Followed by the raw value of a way, or "none". Debug builds and the self test.
    public static let wayArgument = "-ownPictureWay"
    /// The app's picture from the start, also where RealityKit's is fine. For the self test.
    public static let alwaysArgument = "-ownPictureAlways"

    /// The way the app uses, as measured with the device self test `ownPicture` on the owner's
    /// iPad Pro 12.9 (iPadOS 26.4.2) on 2026-09-30, in the black state that a capture kept alive
    /// makes on a later scan of a launch: the layer under the view showed the camera image in its
    /// place (screen 0.441, agreement 0.661, a sampler placed at the cross drawn 2.1 pt from it),
    /// and RealityKit still drew what is in the scene over it (a white box read 0.724). Tried and
    /// not taken: the image on a plane in the scene was not in its place (agreement 0.519 at
    /// best), and a new camera view made in the black state was black too (0.000).
    public static let wayOfTheApp: Way? = .layerUnderView

    public static func way(arguments: [String]) -> Way? {
        guard let index = arguments.firstIndex(of: wayArgument), arguments.indices.contains(index + 1) else {
            return wayOfTheApp
        }
        let value = arguments[index + 1]
        if value == "none" { return nil }
        return Way(rawValue: value) ?? wayOfTheApp
    }

    public static func source(verdict: CameraPictureWatch.Verdict, way: Way?, always: Bool) -> Source {
        guard let way, always || verdict == .black else { return .realityKit }
        return .own(way)
    }
}
