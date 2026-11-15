import Foundation

/// Task b98 (privacy review N7): the iPad's ID in Settings, under Sync, as a label and value row with a Copy button, so
/// a person can send it with a request to delete what this iPad sent to the lab. The value is the ID sync files
/// everything under (`identifierForVendor`).
public enum DeviceIDText {
    public static let rowLabel = "iPad ID"
    public static let copyButton = "Copy"
    public static let footer = "Send this ID with any request to delete what this iPad sent to the lab."

    /// Every text of the row, for the table of `AppMessage`.
    public static var allTexts: [String] {
        [rowLabel, copyButton, footer]
    }
}
