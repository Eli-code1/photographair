import Foundation

/// Why the app runs the shared AR session (task 64). Every run has one, and the intent decides
/// what the configuration may carry.
///
/// Found in the field (pull d, 2026-10-11): after a come back, the reset for a new scan ran the
/// come back's configuration again, with the saved map of the other room as `initialWorldMap`.
/// ARKit then went on looking for that room ("relocalizing"), and five scans in three rooms
/// failed with no wall seen.
public enum SessionConfigurationIntent: String, Sendable, CaseIterable {
    /// A new scan: a new coordinate frame.
    case scan
    /// The annotation configuration on the session of a room: the frame stays.
    case annotate
    /// Coming back to a room with the map that was saved with its scan.
    case comeBack
    /// Task 110: the person tapped Line Up by Corners while the saved map hadn't found the room.
    /// A new annotation configuration without the map, so tracking starts afresh and is normal
    /// within about a second; the two corners then set the origin (`CornerLineUp`). The second
    /// deliberate reset next to the come back, and only when the person asks for it.
    case lineUpByCorners
}

/// Which saved map a run carries.
public enum SessionWorldMapUse: Equatable, Sendable {
    /// No `initialWorldMap`, also when the running configuration has one.
    case none
    /// What the running configuration has, unchanged.
    case asTheSessionHasIt
    /// The map saved with the scan of the room.
    case theSavedMap
}

public struct SessionConfigurationPlan: Equatable, Sendable {
    public var worldMap: SessionWorldMapUse
    public var resetsTracking: Bool
    public var removesExistingAnchors: Bool
    /// True when the configuration is a copy of the running one (RoomPlan's own subclass stays).
    public var continuesTheRunningConfiguration: Bool
}

public enum SessionConfigurationRules {
    public static func plan(for intent: SessionConfigurationIntent) -> SessionConfigurationPlan {
        switch intent {
        case .scan:
            SessionConfigurationPlan(worldMap: .none, resetsTracking: true, removesExistingAnchors: true, continuesTheRunningConfiguration: true)
        case .annotate:
            SessionConfigurationPlan(worldMap: .asTheSessionHasIt, resetsTracking: false, removesExistingAnchors: false, continuesTheRunningConfiguration: true)
        case .comeBack:
            SessionConfigurationPlan(worldMap: .theSavedMap, resetsTracking: true, removesExistingAnchors: true, continuesTheRunningConfiguration: false)
        case .lineUpByCorners:
            SessionConfigurationPlan(worldMap: .none, resetsTracking: true, removesExistingAnchors: true, continuesTheRunningConfiguration: false)
        }
    }

    /// Whether the run with `intent` carries a saved map, given what the running configuration has.
    public static func carriesWorldMap(_ intent: SessionConfigurationIntent, runningConfigurationHasMap: Bool) -> Bool {
        switch plan(for: intent).worldMap {
        case .none: false
        case .asTheSessionHasIt: runningConfigurationHasMap
        case .theSavedMap: true
        }
    }

    /// The flight recorder line of the reset for a new scan.
    public static func resetLine(intent: SessionConfigurationIntent, runningConfigurationHadMap: Bool) -> String {
        "session reset for a new scan intent=\(intent.rawValue) hadWorldMap=\(runningConfigurationHadMap) "
            + "runsWorldMap=\(carriesWorldMap(intent, runningConfigurationHasMap: runningConfigurationHadMap))"
    }
}
