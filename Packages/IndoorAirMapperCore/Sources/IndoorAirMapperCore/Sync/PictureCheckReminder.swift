import Foundation

/// Task b114. The owner, 2026-11-20: "I forgot to check pictures. Can you please implement this as a feature such that
/// there is a reminder or smth so people don't forget to check picture?" The pictures waited on the room's Check
/// Pictures card while Settings said "Everything sent".
///
/// So the reminder rides on moments the person is already in, never on a clock (the owner: "Just poking randomly every
/// 30 minutes seems annoying"): the scan-finished screen, while the person still stands in the room and remembers who
/// was there, and the project screen, which the person passes between rooms. Each is one calm line with Check Pictures
/// right under it. Settings says how many wait in place of "Everything sent" (`SyncStatus.showing(picturesWaiting:)`).
///
/// It reminds only. Nothing here lets a picture go: a person still looks at each one on Check Pictures and taps Done
/// (the university approval rests on this).
public enum PictureCheckReminder {
    /// A room with its count of pictures nobody has decided about.
    public struct Room: Equatable, Sendable, Identifiable {
        public var projectID: UUID
        public var roomID: UUID
        public var name: String
        public var waiting: Int
        /// The room has the mark of the off time (`SyncOffMarks.roomStays`): none of it goes, so its pictures don't
        /// wait for anything (the room screen shows no Check Pictures card for it either).
        public var staysOnThisIPad: Bool
        public var id: UUID { roomID }

        public init(projectID: UUID, roomID: UUID, name: String, waiting: Int, staysOnThisIPad: Bool) {
            self.projectID = projectID
            self.roomID = roomID
            self.name = name
            self.waiting = waiting
            self.staysOnThisIPad = staysOnThisIPad
        }
    }

    /// Only while this iPad sends to the lab (the person said yes and the build has a key): with sending off nothing
    /// goes, so there's nothing to remind about.
    public static func reminds(sendsToLab: Bool, waiting: Int, staysOnThisIPad: Bool) -> Bool {
        sendsToLab && waiting > 0 && !staysOnThisIPad
    }

    /// The rooms that remind, in the order given (the project screen's order).
    public static func rooms(_ rooms: [Room], sendsToLab: Bool) -> [Room] {
        rooms.filter { reminds(sendsToLab: sendsToLab, waiting: $0.waiting, staysOnThisIPad: $0.staysOnThisIPad) }
    }

    /// How many pictures wait in the rooms that remind, for Settings.
    public static func total(_ rooms: [Room], sendsToLab: Bool) -> Int {
        self.rooms(rooms, sendsToLab: sendsToLab).reduce(0) { $0 + $1.waiting }
    }

    /// The button under each line: the room screen's own.
    public static let button = PictureReviewText.cardButton

    /// The scan-finished screen (`AppMessage.scanPicturesWait`): "36 pictures from this room wait for your check
    /// before they go to the lab."
    public static func scanLine(waiting: Int) -> String {
        "\(pictures(waiting)) from this room \(waits(waiting)) for your check before \(goes(waiting)) to the lab."
    }

    /// The project screen (`AppMessage.projectPicturesWait`). It names the room Check Pictures opens; with more rooms
    /// it says how many others wait too, and after Done the line moves on to the next.
    public static func projectLine(rooms: [Room]) -> String? {
        guard let first = rooms.first else { return nil }
        if rooms.count == 1 {
            return "\(pictures(first.waiting)) from \(first.name) \(waits(first.waiting)) for your check before \(goes(first.waiting)) to the lab."
        }
        let others = rooms.count - 1
        return "Pictures from \(first.name) and \(others) other \(others == 1 ? "room" : "rooms") wait for your check before they go to the lab."
    }

    /// Settings, in place of "Everything sent": "36 pictures wait for your check".
    public static func settingsLine(waiting: Int) -> String {
        "\(pictures(waiting)) \(waits(waiting)) for your check"
    }

    private static func pictures(_ count: Int) -> String { "\(count) \(count == 1 ? "picture" : "pictures")" }
    private static func waits(_ count: Int) -> String { count == 1 ? "waits" : "wait" }
    private static func goes(_ count: Int) -> String { count == 1 ? "it goes" : "they go" }

    /// Check Pictures on the scan-finished screen closes the scan, and the room screen opens the check as soon as it
    /// shows. A request nobody picks up soon after runs out, so the check never opens out of the blue later.
    public struct PendingCheck: Equatable, Sendable {
        public static let lastsSeconds: Double = 30
        public var roomID: UUID
        public var askedAt: Date

        public init(roomID: UUID, askedAt: Date) {
            self.roomID = roomID
            self.askedAt = askedAt
        }

        public func opens(roomID: UUID, at date: Date) -> Bool {
            roomID == self.roomID && date.timeIntervalSince(askedAt) <= Self.lastsSeconds
        }
    }

    static var scanTexts: [String] { [scanLine(waiting: 1), scanLine(waiting: 36), button] }

    static var projectTexts: [String] {
        let living = Room(projectID: UUID(), roomID: UUID(), name: "Living Room", waiting: 36, staysOnThisIPad: false)
        let one = Room(projectID: UUID(), roomID: UUID(), name: "Living Room", waiting: 1, staysOnThisIPad: false)
        let kitchen = Room(projectID: UUID(), roomID: UUID(), name: "Kitchen", waiting: 2, staysOnThisIPad: false)
        let hall = Room(projectID: UUID(), roomID: UUID(), name: "Hall", waiting: 9, staysOnThisIPad: false)
        return [[living], [one], [living, kitchen], [living, kitchen, hall]].compactMap { projectLine(rooms: $0) } + [button]
    }

    public static var allTexts: [String] {
        scanTexts + projectTexts + [settingsLine(waiting: 1), settingsLine(waiting: 36)]
    }
}

extension PictureReview {
    /// Task b114: how many pictures of the room nobody has decided about, the same number Check Pictures shows (the same
    /// bytes count once). Cheap: it lists only the picture folders (never the world map, the model or the room's other
    /// files) and hashes a picture only when it is new or changed (`hashes`, shared with the look ahead).
    public static func waitingCount(inRoomDirectory directory: URL, hashes: PictureHashCache = PictureHashCache()) -> Int {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        var waiting: Set<String> = []
        for file in pictureFiles(inRoomDirectory: directory) {
            guard let sha = hashes.hash(of: file.url), book.decisions[sha] == nil else { continue }
            waiting.insert(sha)
        }
        return waiting.count
    }
}
