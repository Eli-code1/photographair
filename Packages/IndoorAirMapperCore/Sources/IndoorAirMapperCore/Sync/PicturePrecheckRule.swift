import Foundation

/// Task b110, ruling 2. The owner, 2026-11-18: "when I click on it, it has to look through the pictures. If you can do
/// that beforehand, that would be very helpful." When the iPad looks through new pictures ahead of time, in the
/// background. The looking itself is `PictureReview.lookAhead`; the app only runs it when this rule says so.
///
/// The look ahead only fills in what the people check and the text check found (`SyncPeopleBook.verdicts`,
/// `textBoxCounts`). It never makes a decision, so it can't let a picture go to the lab: a person still looks at every
/// picture on Check Pictures and taps Done (docs/SYNC.md, the UW approval rests on this).
public enum PicturePrecheckRule {
    /// The moments a pass starts: new pictures are saved while a camera screen shows (the scan, placing), so the
    /// camera stopping is when they're there; the app opening (or coming back) catches pictures from before.
    public enum Moment: String, CaseIterable, Sendable {
        case appOpened, appCameBack, cameraStopped
    }

    /// `ProcessInfo.ThermalState`, in the package's words.
    public enum Heat: Sendable {
        case nominal, fair, serious, critical
    }

    /// The lowest priority there is, so it never slows the screens.
    public static let priority: TaskPriority = .background

    /// One pass at a time. A moment that comes during a pass asks for one more pass after it (`runsAgain`).
    public static func startsAPass(at moment: Moment, passRuns: Bool) -> Bool {
        !passRuns
    }

    /// A moment that came while a pass ran: the pass may already be past the room with the new pictures.
    public static func runsAgain(momentCameDuringThePass: Bool) -> Bool {
        momentCameDuringThePass
    }

    /// Asked before each picture. Never while a camera screen shows (the scan and placing need the iPad's whole
    /// attention), never in Low Power Mode, and never while the iPad is hot. Check Pictures still looks at whatever
    /// the look ahead didn't get to, as it always has.
    public static func mayLook(cameraRuns: Bool, lowPowerMode: Bool, heat: Heat) -> Bool {
        guard !cameraRuns, !lowPowerMode else { return false }
        switch heat {
        case .nominal, .fair: return true
        case .serious, .critical: return false
        }
    }

    /// A picture nobody has decided about, with an answer of either check still missing.
    public static func needsALook(sha256: String, book: SyncPeopleBook) -> Bool {
        book.decisions[sha256] == nil && (book.verdicts[sha256] == nil || book.textBoxCounts[sha256] == nil)
    }
}
