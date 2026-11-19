import Foundation

/// Task b98 (privacy review N7): the iPad's ID as a label and value row with a Copy button, so a person can send it with
/// a request to delete what this iPad sent to the lab. The value is the ID sync files everything under
/// (`identifierForVendor`). Task b110 (the owner, 2026-11-18): it moved from Settings, Sync to Diagnostics.
public enum DeviceIDText {
    public static let rowLabel = "iPad ID"
    public static let copyButton = "Copy"
    public static let footer = "Send this ID with any request to delete what this iPad sent to the lab."
    /// Where the row is, in the words of the privacy policy and the tester guide.
    public static let whereItIs = "Settings, under \(DiagnosticsText.title)"

    /// Every text of the row, for the table of `AppMessage`.
    public static var allTexts: [String] {
        [rowLabel, copyButton, footer]
    }
}
