import Foundation

/// Design batch E, point 4 (review D, A10, N1): the title of an alert says what failed, in place of
/// "Something Went Wrong". The message under it says why and what to do.
public enum AlertTitles {
    public static let projectsNotLoaded = "Projects Not Loaded"
    public static let projectNotDeleted = "Project Not Deleted"
    public static let projectNotLoaded = "Project Not Loaded"
    public static let roomNotCreated = "Room Not Created"
    public static let roomNotLoaded = "Room Not Loaded"
    public static let roomNotSaved = "Room Not Saved"
    public static let changesNotLoaded = "Changes Not Loaded"
    public static let changeNotSaved = "Change Not Saved"
    /// Polish pass 2026-11-16: the two titles that were still written in the views.
    public static let projectNotCreated = "Project Not Created"
    public static let demoNotAdded = "Demo Project Not Added"

    public static var all: [String] {
        [projectsNotLoaded, projectNotDeleted, projectNotLoaded, roomNotCreated, roomNotLoaded, roomNotSaved, changesNotLoaded, changeNotSaved,
         projectNotCreated, demoNotAdded]
    }
}
