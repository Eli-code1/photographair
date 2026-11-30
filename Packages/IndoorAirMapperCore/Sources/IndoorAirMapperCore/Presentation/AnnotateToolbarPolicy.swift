import Foundation

/// The tools of the live annotation screen (spec §19): the bottom toolbar plus the More menu.
/// Design D (review D, G6): the Reference Point tool is gone; points saved before stay in the room,
/// the 3D model and the export.
public enum AnnotateTool: String, CaseIterable, Sendable {
    case sampler, hvac, measure, photo, hvacCandidates
}

public struct AnnotateToolbarState: Equatable, Sendable {
    /// The AR session holds the coordinate frame of this room (`activeRoomID == roomID`).
    public var isRoomActive: Bool
    /// `ARSessionManager.isPlacementAllowed`.
    public var isPlacementAllowed: Bool
    /// The camera is running and has delivered a frame.
    public var hasCameraFrame: Bool
    /// A form is open or a save is in progress.
    public var isBusy: Bool
    public var automaticHVACDetectionEnabled: Bool
    /// The session holds the verified frame of this room (`ARSessionManager.isFrameVerified`).
    /// While false, nothing may be placed, no marker is drawn, and photos get no camera pose.
    public var isFrameVerified: Bool

    public init(isRoomActive: Bool, isPlacementAllowed: Bool, hasCameraFrame: Bool, isBusy: Bool, automaticHVACDetectionEnabled: Bool, isFrameVerified: Bool = true) {
        self.isFrameVerified = isFrameVerified
        self.isRoomActive = isRoomActive
        self.isPlacementAllowed = isPlacementAllowed
        self.hasCameraFrame = hasCameraFrame
        self.isBusy = isBusy
        self.automaticHVACDetectionEnabled = automaticHVACDetectionEnabled
    }
}

public enum AnnotateToolbarPolicy {
    /// Design D (review D, rank 10, G5, G7): the tasks of the room in reach, then Possible Vents.
    public static let mainTools: [AnnotateTool] = [.sampler, .hvac, .photo, .hvacCandidates]
    /// Under More: Measure, rarely needed (the distances to the vents are worked out anyway).
    public static let moreTools: [AnnotateTool] = [.measure]

    /// "Possible Vents (3)" when the app found some, as the list's own title says.
    public static func ventsFoundTitle(count: Int?) -> String {
        guard let count, count > 0 else { return AppWords.ventsFoundTool }
        return HVACCandidateText.listTitle(count: count)
    }

    /// Build 78: while the CO2 page waits for the place of its sensor there's one thing to do. A
    /// tool would leave that aim with nothing to go back to.
    public static func showsTools(isPlacingCO2Sensor: Bool) -> Bool {
        !isPlacingCO2Sensor
    }

    /// Whether a tool can be chosen. Choosing a placing tool stays possible while placing is not
    /// allowed, so the user sees the hint and the reason; the Place button itself is gated by
    /// `canPlace`.
    public static func isEnabled(_ tool: AnnotateTool, state: AnnotateToolbarState) -> Bool {
        guard !state.isBusy else { return false }
        switch tool {
        case .sampler, .hvac, .measure:
            return state.isRoomActive && state.isFrameVerified
        case .photo:
            // A reference photo is useful even while the frame is being verified; it is then
            // stored without a camera pose (`recordsCameraPose`).
            return state.isRoomActive && state.hasCameraFrame
        case .hvacCandidates:
            // Confirming a candidate stores a vent position, so in live AR it needs the verified
            // frame like the placing tools.
            return state.automaticHVACDetectionEnabled && state.isFrameVerified
        }
    }

    /// Whether a position may be determined and stored now. Checked again immediately before
    /// every save (docs/AR-SESSION-RULES.md rule 4).
    public static func canPlace(state: AnnotateToolbarState) -> Bool {
        !state.isBusy && state.isRoomActive && state.isFrameVerified && state.isPlacementAllowed
    }

    /// A camera pose from a frame that is not verified to be in the frame of the scan would put
    /// the photo at a wrong place in the room, so it is left out rather than stored. An alignment
    /// lock on placing does not make the pose wrong, so only the verified frame counts here.
    public static func recordsCameraPose(state: AnnotateToolbarState) -> Bool {
        state.isRoomActive && state.isFrameVerified
    }
}

public enum AnnotateConstants {
    /// One tap of Rotate turns a marker this far about world up (spec §25).
    public static let rotationStepDegrees: Float = 15
    public static var rotationStepRadians: Float { rotationStepDegrees * .pi / 180 }
}

/// Reference photo categories (spec §46), in the order the picker shows them.
public enum PhotoCategoryChoices {
    public static let all: [PhotoCategory] = [.roomOverview, .sampler, .hvac, .doorway, .window, .other]

    public static func displayName(_ category: PhotoCategory) -> String {
        switch category {
        case .roomOverview: return "Room overview"
        case .sampler: return "Sampler"
        case .hvac: return AppWords.ventPhotoCategory
        case .doorway: return "Doorway"
        case .window: return "Window"
        case .other: return "Other"
        }
    }
}

/// Label scale for markers in the live AR view. The AR view shows real size, so markers are not
/// kept at a fixed screen size as in the review. Only labels grow, and only a little, so sampler
/// IDs stay readable from across a room. Across a room a label keeps at least its design size (9 cm letters).
/// Task 147: up close it shrinks, so its letters are never taller on screen than `largestTextPoints`. In the owner's
/// video a sampler's name half a meter away kept its 9 cm letters and filled the screen.
public enum LiveMarkerLabelScale {
    public static let range: ClosedRange<Float> = 1...3
    /// About twice body text: as big as a label looks from three meters away.
    public static let largestTextPoints: Float = 32

    public static func scale(distanceMeters: Float, viewportHeightPoints: Float, verticalFOVRadians: Float) -> Float {
        let screenScale = ReviewMarkerScale.scale(distanceMeters: distanceMeters, viewportHeightPoints: viewportHeightPoints, verticalFOVRadians: verticalFOVRadians)
        let scale = min(max(screenScale, range.lowerBound), range.upperBound)
        guard distanceMeters.isFinite, distanceMeters > 0, viewportHeightPoints.isFinite, viewportHeightPoints > 0,
              verticalFOVRadians.isFinite, verticalFOVRadians > 0, verticalFOVRadians < .pi else { return scale }
        let metersPerPoint = 2 * distanceMeters * tan(verticalFOVRadians / 2) / viewportHeightPoints
        let closeUp = largestTextPoints * metersPerPoint / ReviewMarkerScale.designTextHeightMeters
        return min(scale, max(closeUp, 0.01))
    }
}
