import Foundation
import simd

/// The two parts of the review's view control. Only one is active, so the control always shows
/// which view the camera is in.
public enum ReviewViewMode: String, CaseIterable, Sendable {
    case threeD, top

    public var title: String {
        switch self {
        case .threeD: return "3D"
        case .top: return "Top"
        }
    }

    public var accessibilityLabel: String { "\(title) view" }
}

/// What the person did to the review camera.
public enum ReviewCameraAction: Equatable, Sendable {
    case choose(ReviewViewMode), reset, orbit, pan, zoom
}

public struct ReviewViewModeChange: Equatable, Sendable {
    public var mode: ReviewViewMode
    /// True when the app moves the camera itself (to the framed view of `mode`). Gestures move the
    /// camera on their own and only ever change the mode.
    public var movesCamera: Bool

    public init(mode: ReviewViewMode, movesCamera: Bool) {
        self.mode = mode
        self.movesCamera = movesCamera
    }
}

public enum ReviewViewModeRule {
    public static func change(from current: ReviewViewMode, action: ReviewCameraAction) -> ReviewViewModeChange {
        switch action {
        case .choose(let mode):
            // Tapping the part that is already active does nothing, so it never looks broken.
            return ReviewViewModeChange(mode: mode, movesCamera: mode != current)
        case .reset:
            return ReviewViewModeChange(mode: current, movesCamera: true)
        case .orbit:
            // Top is a fixed straight-down view; turning the view leaves it.
            return ReviewViewModeChange(mode: .threeD, movesCamera: false)
        case .pan, .zoom:
            return ReviewViewModeChange(mode: current, movesCamera: false)
        }
    }
}

public extension OrbitCamera {
    /// A camera part of the way from this one to `end`, for a short switching animation. The
    /// azimuth turns the short way around; `fraction` is clamped to 0...1 and 1 gives `end` exactly.
    func interpolated(to end: OrbitCamera, fraction: Float) -> OrbitCamera {
        let t = min(max(fraction, 0), 1)
        if t >= 1 { return end }
        if t <= 0 { return self }
        var turn = (end.azimuthRadians - azimuthRadians).truncatingRemainder(dividingBy: 2 * .pi)
        if turn > .pi { turn -= 2 * .pi }
        if turn < -.pi { turn += 2 * .pi }
        return OrbitCamera(
            target: target + (end.target - target) * t,
            distance: distance + (end.distance - distance) * t,
            azimuthRadians: azimuthRadians + turn * t,
            elevationRadians: elevationRadians + (end.elevationRadians - elevationRadians) * t
        )
    }
}
