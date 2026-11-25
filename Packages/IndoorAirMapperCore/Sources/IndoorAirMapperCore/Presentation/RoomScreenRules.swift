import Foundation

/// Design batch B, point 2 (review D, rank 7): the room screen. The big button of task 66 stays
/// alone at the top; these are the plain rows under it and the words of the form.
public enum RoomScreenRow: String, Sendable, CaseIterable {
    /// Task b85: `placeSamplersAndVents` once the room has a sampler, right above Scan Again.
    case reviewIn3D, vents, placeSamplersAndVents, scanAgain
}

public enum RoomScreenRules {
    /// The rows under the big button, in the order of the work: look at the room in 3D, the
    /// possible vents, and scanning again last.
    public static func rows(of layout: RoomActionsLayout) -> [RoomScreenRow] {
        var rows: [RoomScreenRow] = []
        if layout.showsReviewRow { rows.append(.reviewIn3D) }
        if layout.showsCandidates { rows.append(.vents) }
        if layout.showsPlaceRow { rows.append(.placeSamplersAndVents) }
        if layout.showsScanAgainRow { rows.append(.scanAgain) }
        return rows
    }

    /// The words of a row: the same as the big button of the same step.
    public static func title(of row: RoomScreenRow) -> String {
        switch row {
        case .reviewIn3D: return RoomFirstButtonRule.title(of: .reviewIn3D)
        case .vents: return RoomFirstButtonRule.candidatesTitle
        case .placeSamplersAndVents: return RoomFirstButtonRule.title(of: .annotateInAR)
        case .scanAgain: return RoomFirstButtonRule.scanAgainTitle
        }
    }

    /// The line that this iPad cannot scan: once, under the big button, only on an iPad without
    /// the scanner, and only when the screen offers a scan (Scan Room or Scan Again).
    public static func showsCannotScanLine(isLiDARSupported: Bool, layout: RoomActionsLayout) -> Bool {
        !isLiDARSupported && (layout.first == .scanRoom || layout.showsScanAgainRow)
    }
}

/// Task b110, ruling 1 (the owner, 2026-11-18: "have people scan a room first before they can do much else in the room
/// profile"): what the room screen offers besides its actions and its details.
public struct RoomTasks: Equatable, Sendable {
    /// "Scan the room first. Everything else builds on it." under Scan Room.
    public var showsScanFirstLine: Bool
    /// The CO2 row: after the scan, or whenever the room already holds a reading.
    public var showsCO2Row: Bool
    /// The Check Pictures card, whenever a picture waits (also in a room without a scan).
    public var showsPictureCheck: Bool
}

extension RoomScreenRules {
    /// A room without a scan offers only Scan Room (`RoomFirstButtonRule.layout`) and its details. What anyone
    /// recorded there without a scan (a CO2 reading, pictures) still shows, so nothing disappears.
    public static func tasks(isScanned: Bool, hasCO2Readings: Bool, picturesWaiting: Int) -> RoomTasks {
        RoomTasks(
            showsScanFirstLine: !isScanned,
            showsCO2Row: isScanned || hasCO2Readings,
            showsPictureCheck: picturesWaiting > 0
        )
    }
}

/// The words of the room form. No footers explain the questions ("Not sure" covers what the
/// iPad cannot tell).
public enum RoomScreenText {
    public static let nameLabel = "Name"
    public static let numberLabel = "Number"
    /// Task b110: the one line under Scan Room until the room has a scan.
    public static let scanFirstLine = "Scan the room first. Everything else builds on it."
    /// The one row that opens the log of changes of doors, windows and the heating answer.
    public static let historyTitle = "History"
    /// Polish pass 2026-11-16: the footer of the History page, from the package (it was written in the view), with what
    /// a person can do in place of "Entries cannot be deleted".
    public static let historyFooter = "Every change of a door, a window, or the heating answer is kept for good. To correct a wrong entry, open it."

    /// The value of the History row: "No changes", "1 change", "3 changes".
    public static func historyValue(count: Int) -> String {
        switch count {
        case 0: return "No changes"
        case 1: return "1 change"
        default: return "\(count) changes"
        }
    }

    /// Audit CO2UI-17: the form's headers and the occupancy row, which were typed in the view.
    public static let roomHeader = "Room"
    public static let conditionsHeader = "Conditions"
    public static let occupancyHeader = "Occupancy"
    public static let occupancyLabel = "People usually in the room"
    /// The example in the empty occupancy field.
    public static let occupancyPlaceholder = "10"
    public static let notesHeader = "Notes"
    public static let okButton = "OK"

    public static var allTexts: [String] {
        [nameLabel, numberLabel, scanFirstLine, historyTitle, historyValue(count: 0), historyValue(count: 3), historyFooter,
         roomHeader, conditionsHeader, occupancyHeader, occupancyLabel, notesHeader, okButton]
    }
}
