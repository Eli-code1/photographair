import Foundation

/// How the status line is marked on the screen. The owner, 2026-10-27: the status isn't an option,
/// so it shows as a line with a mark on the screen's background, never as a row or a button.
public enum SyncLook: Equatable, Sendable {
    case done, sending, waiting, paused, refused, off
}

/// Task 81: the texts of Settings, Sync. The lab's words: things are "sent to the lab". Nothing
/// on the screen names the machinery. There's no Sync now: it sends by itself (2026-10-27).
public enum SyncText {
    public static let sectionTitle = "Sync"
    public static let cellularSwitch = "Use cellular"
    public static let pauseSwitch = "Pause sync"
    static let lastSentPrefix = "Last sent"
    public static let lastSentNever = "Nothing sent yet"
    /// Task 88: it sends while the app is open and for a short while after you leave it. Task 90: and
    /// while the iPad charges on Wi-Fi, with the app closed.
    public static let footer = "Rooms and pictures upload to LabKey over Wi-Fi while the app is open (and for a short while after you leave it), as long as the iPad has charge to spare. Uploads also run while the iPad charges on Wi-Fi, so leave it plugged in to catch up. Pictures upload only after you approve them on the room's screen. Any you mark to keep stay on the iPad. Pause it to keep new uploads from starting. What's already under way still finishes. To stop everything, turn off Send to the lab."
    public static let notSetUpFooter = "This build sends nothing to the lab. Rooms stay on the iPad until you export or share them."

    public static func statusLine(_ status: SyncStatus) -> String {
        switch status {
        case .notSetUp: return "Sync is not set up in this build"
        case .paused: return "Paused"
        case .notSending: return notSendingLine
        case .waitingForWiFi: return "Waiting for Wi-Fi"
        case .held(let hold, let filesLeft):
            switch hold {
            case .noConnection, .lowBattery, .lowDataMode, .cameraScreen: return holdLine(hold) + ", " + filesLeftText(filesLeft)
            case .wiFiOnly, .paused, .noConsent, .notSetUp: return holdLine(hold)
            }
        case .heldUncounted(let hold): return holdLine(hold)
        case .sending(let filesLeft): return "Sending, " + filesLeftText(filesLeft)
        case .sendingUncounted: return "Sending"
        case .tryingAgain(let filesLeft): return filesLeft == 0 ? stoppedLine : filesLeftText(filesLeft) + ", trying again soon"
        case .everythingSent: return "Everything sent"
        case .labRefused: return labRefusedLine
        case .labKeyUnavailable: return labKeyUnavailableLine
        case .picturesWaitForCheck(let count): return PictureCheckReminder.settingsLine(waiting: count)
        }
    }

    /// Task b86a: the room screen of a room recorded into while sending was off, once sending is on, asks
    /// once (`AppMessage.roomNotSentQuestion`, shouldKnow; `SyncOffChoice`). It took the place of b85a's
    /// line "Recorded while Send to the lab was off, so it stays on this iPad."
    public static let roomNotSentQuestion = "This room hasn't been sent to the lab. Send it now?"
    /// Fix round 1 (review note 6): the question for a room the lab already has an earlier version of.
    public static let roomChangesNotSentQuestion = "This room's changes haven't gone to the lab. Send them now?"
    /// Under the question, only when the room's project goes with it (its details were held too). Fix
    /// round 1: it names what goes, the fields of project.json and its ProjectVersions row.
    public static let roomNotSentProjectToo = "Its project's details go too: the name, date, site, and notes."
    /// Fix round 1: where the question is, when the answer couldn't be written (`AppMessage.roomAnswerNotSaved`).
    public static let roomAnswerNotSaved = "Your answer couldn't be saved, so this room stays on this iPad for now. Try again."
    public static let sendRoomButton = "Send to the Lab"
    public static let keepRoomButton = "Keep on This iPad"
    /// The way back from Keep on This iPad, a plain row in the room's menu; it asks the same question.
    public static let sendRoomRow = "Send This Room to the Lab"

    /// The person's answer: sending is off.
    public static let notSendingLine = "Not sending to the lab"

    /// Task 99 (audit TEST-6): the last run stopped before it knew how many files were left (the key refused, no answer).
    public static let stoppedLine = "The last send didn't finish, so the iPad will try again."

    /// Task 87: the last send was refused by the lab.
    public static let labRefusedLine = "The lab didn't take the last send, so the iPad will try again."

    /// Task 150: LabKey refused the key (rejected or revoked). Never the status code or what the server said; those stay
    /// in the flight recorder. Everything waits on the iPad and goes once LabKey takes requests again.
    public static let labKeyUnavailableLine = "LabKey connection is temporarily unavailable."

    /// A hold's own line, without a count.
    static func holdLine(_ hold: SyncHold) -> String {
        switch hold {
        case .noConnection: return "Waiting for a connection"
        case .lowBattery: return "Waiting for power"
        case .lowDataMode: return "Waiting for Low Data Mode to end"
        case .wiFiOnly: return "Waiting for Wi-Fi"
        case .cameraScreen: return "Waiting for the camera to close"
        case .paused: return "Paused"
        case .noConsent: return notSendingLine
        case .notSetUp: return "Sync is not set up in this build"
        }
    }

    static func filesLeftText(_ count: Int) -> String {
        "\(count) \(count == 1 ? "file" : "files") left"
    }

    public static func look(of status: SyncStatus) -> SyncLook {
        switch status {
        case .everythingSent: return .done
        case .sending, .sendingUncounted: return .sending
        case .tryingAgain, .waitingForWiFi, .picturesWaitForCheck, .labKeyUnavailable: return .waiting
        case .paused, .notSending: return .paused
        case .labRefused: return .refused
        case .notSetUp: return .off
        case .held(let hold, _), .heldUncounted(let hold):
            switch hold {
            case .noConnection, .lowBattery, .lowDataMode, .wiFiOnly, .cameraScreen: return .waiting
            case .paused, .noConsent: return .paused
            case .notSetUp: return .off
            }
        }
    }

    /// The small line under the status: "Last sent 14 Oct 2026 at 1:00 AM", or "Nothing sent yet".
    public static func lastSentLine(_ date: Date?, timeZone: TimeZone = .current) -> String {
        guard let date else { return lastSentNever }
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return lastSentPrefix + " " + formatter.string(from: date)
    }

    /// The small line under the status, or nil. Polish pass 2026-11-16: "Everything sent" over "Nothing sent yet"
    /// read as a contradiction, so with nothing waiting and nothing sent yet the status stands alone.
    public static func detailLine(for status: SyncStatus, lastSentAt: Date?, timeZone: TimeZone = .current) -> String? {
        if status == .everythingSent, lastSentAt == nil { return nil }
        return lastSentLine(lastSentAt, timeZone: timeZone)
    }

    /// Every text of the section, for the table of `AppMessage`.
    public static var allTexts: [String] {
        [sectionTitle, cellularSwitch, pauseSwitch, lastSentPrefix, lastSentNever, footer, notSetUpFooter]
            + [SyncStatus.notSetUp, .paused, .notSending, .waitingForWiFi, .held(.noConnection, filesLeft: 3), .held(.lowBattery, filesLeft: 3),
               .held(.lowDataMode, filesLeft: 3), .held(.cameraScreen, filesLeft: 3), .sending(filesLeft: 42), .sending(filesLeft: 1), .tryingAgain(filesLeft: 7), .tryingAgain(filesLeft: 0), .everythingSent, .labRefused, .labKeyUnavailable,
               .sendingUncounted, .heldUncounted(.noConnection), .heldUncounted(.lowBattery), .heldUncounted(.lowDataMode), .heldUncounted(.cameraScreen),
               .picturesWaitForCheck(count: 1), .picturesWaitForCheck(count: 36)].map(statusLine)
    }
}
