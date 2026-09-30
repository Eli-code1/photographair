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
        /// The image on a plane far behind everything in the scene, renewed every frame.
        case sceneBackground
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

    /// The way the app uses. Nil until the iPad has shown which way gives a picture where
    /// RealityKit's is black: nothing is built in on a guess.
    public static let wayOfTheApp: Way? = nil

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
