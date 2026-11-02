import Foundation

/// What the session says about the room's coordinate frame, read from `ARSessionManager`.
public struct AnnotateFrameState: Equatable, Sendable {
    public var isFrameVerified: Bool
    public var isVerifyingFrame: Bool
    public var offersTryAgain: Bool
    public var hasGivenUp: Bool

    public init(isFrameVerified: Bool, isVerifyingFrame: Bool, offersTryAgain: Bool, hasGivenUp: Bool) {
        self.isFrameVerified = isFrameVerified
        self.isVerifyingFrame = isVerifyingFrame
        self.offersTryAgain = offersTryAgain
        self.hasGivenUp = hasGivenUp
    }
}

/// What the annotation screen shows for a frame state. While the frame is not verified no marker
/// is drawn: an empty camera view is honest, markers in the wrong place are not.
public struct AnnotateFramePresentation: Equatable, Sendable {
    public static let openReviewTitle = "Open Review in 3D"
    public static let useReviewNote = "Use Review in 3D to add or move things."

    public var showsMarkers: Bool
    public var showsProgress: Bool
    public var showsTryAgain: Bool
    public var showsOpenReview: Bool

    public init(_ state: AnnotateFrameState) {
        showsMarkers = state.isFrameVerified
        showsProgress = !state.isFrameVerified && state.isVerifyingFrame
        showsOpenReview = !state.isFrameVerified && state.hasGivenUp
        showsTryAgain = !state.isFrameVerified && state.offersTryAgain && !state.isVerifyingFrame && !state.hasGivenUp
    }
}
