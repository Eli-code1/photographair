import Foundation

/// Task b109: whether a launch takes the room's location from iPadOS, takes none, or takes a simulated place.
public enum RoomLocationMode: Equatable, Sendable {
    case live
    case off
    case simulated(latitude: Double, longitude: Double)
}

public enum RoomLocationSwitch {
    /// Turns the location off for a launch of a debug build.
    public static let offArgument = "-roomLocationOff"
    /// Debug builds only: `-uiTestingRoomLocation 43.0731,-89.4012` gives that place, without iPadOS.
    public static let simulatedArgument = "-uiTestingRoomLocation"
    /// Fix round 1 (review finding 2): launches nobody answers iPadOS's question in, so they never ask or wait: the
    /// UI tests' stores, the iPad drive (`IPadDriveScenario.launchArgument`) and the device self test
    /// (`DeviceSelfTest.launchArgument` in the app).
    public static let unattendedArguments = ["-uiTestingInMemoryStore", "-uiTestingTemporaryDiskStore", "-ipadDrive", "-deviceSelfTest"]

    /// Audit APP-5: a TestFlight build reads no launch argument here, so it always takes the location from iPadOS (the
    /// person's own answer to iPadOS's question still decides).
    public static func mode(arguments: [String], isDebugBuild: Bool) -> RoomLocationMode {
        guard isDebugBuild else { return .live }
        if let index = arguments.firstIndex(of: simulatedArgument), arguments.indices.contains(index + 1) {
            let parts = arguments[index + 1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2 { return .simulated(latitude: parts[0], longitude: parts[1]) }
        }
        let off = [offArgument] + unattendedArguments
        return arguments.contains(where: off.contains) ? .off : .live
    }
}
