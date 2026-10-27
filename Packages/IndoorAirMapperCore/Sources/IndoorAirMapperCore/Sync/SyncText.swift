import Foundation

/// Task 81: the texts of Settings, Sync. The lab's words: things are "sent to the lab". Nothing
/// on the screen names the machinery.
public enum SyncText {
    public static let sectionTitle = "Sync"
    public static let syncNowRow = "Sync now"
    public static let cellularSwitch = "Use cellular"
    public static let pauseSwitch = "Pause sync"
    public static let lastSentLabel = "Last sent"
    public static let lastSentNever = "Nothing yet"
    /// Task 88: it sends while the app is open and for a short while after you leave it. Task 90: and
    /// while the iPad charges on Wi-Fi, with the app closed.
    public static let footer = "Rooms and their pictures are sent to the lab over Wi-Fi while the app is open (and for a short while after you leave it), as long as the iPad has charge to spare. It also sends while the iPad charges on Wi-Fi, so leave it plugged in to catch up. Pause it for a day you'd rather nothing left the iPad."
    public static let notSetUpFooter = "This build sends nothing to the lab. Rooms stay on the iPad until you export or share them."

    public static func statusLine(_ status: SyncStatus) -> String {
        switch status {
        case .notSetUp: return "Sync is not set up in this build"
        case .paused: return "Paused"
        case .waitingForWiFi: return "Waiting for Wi-Fi"
        case .held(let hold, let filesLeft):
            switch hold {
            case .noConnection: return "Waiting for a connection, " + filesLeftText(filesLeft)
            case .lowBattery: return "Waiting for power, " + filesLeftText(filesLeft)
            case .lowDataMode: return "Waiting for Low Data Mode to end, " + filesLeftText(filesLeft)
            case .wiFiOnly: return "Waiting for Wi-Fi"
            case .paused: return "Paused"
            case .notSetUp: return "Sync is not set up in this build"
            }
        case .sending(let filesLeft): return "Sending, " + filesLeftText(filesLeft)
        case .tryingAgain(let filesLeft): return filesLeftText(filesLeft) + ", trying again soon"
        case .everythingSent: return "Everything sent"
        case .labRefused: return labRefusedLine
        }
    }

    /// Task 87: the last send was refused by the lab.
    public static let labRefusedLine = "The lab didn't take the last send. It tries again."

    static func filesLeftText(_ count: Int) -> String {
        "\(count) \(count == 1 ? "file" : "files") left"
    }

    /// "14 Oct 2026 at 1:00 AM", or "Nothing yet".
    public static func lastSentValue(_ date: Date?, timeZone: TimeZone = .current) -> String {
        guard let date else { return lastSentNever }
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// Every text of the section, for the table of `AppMessage`.
    public static var allTexts: [String] {
        [sectionTitle, syncNowRow, cellularSwitch, pauseSwitch, lastSentLabel, lastSentNever, footer, notSetUpFooter]
            + [SyncStatus.notSetUp, .paused, .waitingForWiFi, .held(.noConnection, filesLeft: 3), .held(.lowBattery, filesLeft: 3),
               .held(.lowDataMode, filesLeft: 3), .sending(filesLeft: 42), .sending(filesLeft: 1), .tryingAgain(filesLeft: 7), .everythingSent, .labRefused].map(statusLine)
    }
}
