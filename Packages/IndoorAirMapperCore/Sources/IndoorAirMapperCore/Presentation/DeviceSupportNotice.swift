import Foundation

/// What the first screen says on an iPad that has no LiDAR scanner. The store offers the app to
/// every iPad with ARKit, and there is no way to ask the store for the scanner, so the app says
/// it itself, before anybody makes a project and walks to a room.
public enum DeviceSupportNotice {
    /// Nil on an iPad that can scan: then nothing is shown.
    public static func notice(scannerAvailable: Bool) -> Notice? {
        scannerAvailable ? nil : Notice()
    }

    public struct Notice: Equatable, Sendable {
        public let headline = "This iPad can't scan rooms."
        public var firstLine: String { "\(AppIdentity.screenName) needs an iPad or iPhone with a LiDAR scanner." }
        /// Design E (review D, A3): the one quiet line under the project list.
        public let quietLine = "This iPad can't scan rooms, but you can still review rooms in 3D and export."
        public let detailsTitle = "Which iPad and iPhone Models Work?"
        public let models = [
            "iPad Pro 11-inch, 2nd generation (2020) or newer",
            "iPad Pro 12.9-inch, 4th generation (2020) or newer",
            "iPad Pro 13-inch (M4) or newer",
            "iPhone 12 Pro, iPhone 12 Pro Max or a newer Pro model",
        ]
        public let whatStillWorks = "On this iPad you can still look at rooms in 3D and make exports; "
            + "scanning a room and placing with the camera aren't possible."
    }
}
