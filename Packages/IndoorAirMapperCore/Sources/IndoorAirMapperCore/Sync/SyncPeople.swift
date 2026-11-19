import Foundation
import simd

/// The owner, 2026-10-27: "any photos with any people in them are not uploaded". Apple's check on
/// the iPad misses part of a person (a foot, a hand, the edge of a shirt), so a person decides:
/// a picture of a room (a photo, a scan picture, an answered picture) goes to the lab only once
/// someone has looked at it on the room's Check pictures screen and left it as "can go". The check
/// on the iPad marks the pictures it thinks show people as "stays" before the person looks, and
/// the person can change any mark. A picture nobody has looked at yet waits on the iPad; one marked
/// "stays" never leaves it. Nothing about a picture that waits or stays goes to the lab.
public protocol SyncPeopleChecking: Sendable {
    /// True when the picture shows a person or a face. Throws when the picture can't be read.
    func showsPeople(imageAt url: URL) async throws -> Bool
}

/// The owner, 2026-10-31: private information in pictures, not only people. Papers, screens,
/// whiteboards and badges carry it, so a picture with readable text is held back the same way.
public protocol SyncTextChecking: Sendable {
    /// How many word boxes in the picture count as text (`PictureTextRule`). Never the words.
    /// Throws when the picture can't be read or the look can't run.
    func textBoxCount(imageAt url: URL) async throws -> Int
}

/// What the check on the iPad thought.
public enum SyncPeopleVerdict: String, Codable, Sendable {
    case noPeople, showsPeople
}

/// What the person decided.
public enum PictureDecision: String, Codable, Sendable {
    case send, stays
}

/// The room's verdicts and decisions, kept by the picture's SHA-256 in `people-check.json` in the
/// room folder, so a changed picture is looked at again. The file never goes to the lab.
public struct SyncPeopleBook: Codable, Sendable, Equatable {
    public static let fileName = "people-check.json"
    public var schemaVersion = 1
    public var verdicts: [String: SyncPeopleVerdict] = [:]
    public var decisions: [String: PictureDecision] = [:]
    /// How many word boxes the text check counted in each picture. A count only, never the words.
    public var textBoxCounts: [String: Int] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        verdicts = try container.decodeIfPresent([String: SyncPeopleVerdict].self, forKey: .verdicts) ?? [:]
        decisions = try container.decodeIfPresent([String: PictureDecision].self, forKey: .decisions) ?? [:]
        textBoxCounts = try container.decodeIfPresent([String: Int].self, forKey: .textBoxCounts) ?? [:]
    }

    /// The one send decision: a person looked at this picture and left it as "can go". The sync and
    /// the zip of Share pictures for research both ask this.
    public func lets(sha256: String) -> Bool {
        decisions[sha256] == .send
    }

    /// A person marked this picture to stay here. An export reads this: a picture nobody has decided about
    /// still goes in one, which is the person's own record, and they choose where it goes.
    public func keepsOnThisIPad(sha256: String) -> Bool {
        decisions[sha256] == .stays
    }

    public static func load(fromDirectory directory: URL) -> SyncPeopleBook {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)),
              let book = try? JSONCoding.decoder().decode(SyncPeopleBook.self, from: data) else { return SyncPeopleBook() }
        return book
    }

    public func save(toDirectory directory: URL) throws {
        try JSONCoding.encoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// Task b110: the screen, Done and the look ahead in the background each change the book. One at a time, each reads
    /// the newest book, changes its part and writes it, so none of them drops what another wrote meanwhile.
    private static let writeLock = NSLock()

    public static func update(inDirectory directory: URL, _ change: (inout SyncPeopleBook) -> Void) throws {
        try writeLock.withLock {
            var book = load(fromDirectory: directory)
            change(&book)
            try book.save(toDirectory: directory)
        }
    }

    /// What the checks found, added where the book has nothing yet. Never a decision.
    mutating func add(_ found: PictureLook, sha256: String) {
        if verdicts[sha256] == nil, let verdict = found.verdict { verdicts[sha256] = verdict }
        if textBoxCounts[sha256] == nil, let boxes = found.textBoxes { textBoxCounts[sha256] = boxes }
    }
}

/// What the people check and the text check said about one picture; nil where a check couldn't read it.
struct PictureLook: Equatable, Sendable {
    var verdict: SyncPeopleVerdict?
    var textBoxes: Int?
}

public enum SyncPeopleFilter {
    /// The picture kinds with a sidecar of the same name beside them (a photo has none).
    static let withSidecar: Set<SyncFileKind> = [.scanPicture, .answeredPicture]

    /// The manifest with only the pictures a person let go (and their sidecars), and how many
    /// pictures wait or stay on the iPad.
    public static func apply(_ manifest: [SyncFile], directory: URL) -> (manifest: [SyncFile], keptBack: Int) {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        var stays: Set<String> = []
        for file in manifest where file.kind.pictureKind != nil && !book.lets(sha256: file.sha256) {
            stays.insert(file.relativePath)
            if withSidecar.contains(file.kind) { stays.insert(sidecarPath(of: file.relativePath)) }
        }
        let pictures = manifest.filter { $0.kind.pictureKind != nil && stays.contains($0.relativePath) }.count
        return (manifest.filter { !stays.contains($0.relativePath) }, pictures)
    }

    /// "dataset-frames/frame-0001.jpg" -> "dataset-frames/frame-0001.json".
    static func sidecarPath(of picturePath: String) -> String {
        (picturePath as NSString).deletingPathExtension + ".json"
    }
}

/// One picture on the Check pictures screen.
public struct ReviewPicture: Sendable, Equatable, Identifiable {
    /// The file, not its contents. The screen shows the same bytes once (`PictureReview.groups`).
    public var id: String { relativePath }
    public let relativePath: String
    public let url: URL
    public let sha256: String
    public let kind: SyncFileKind
    /// A scan picture is the camera's own landscape image: the quarter turns (0, 90, 180, 270
    /// degrees clockwise) that put the room's up at the top. Zero for the others.
    public let turnDegrees: Int
}

/// The room's Check pictures screen: which pictures wait for a look, the marks the check on the
/// iPad puts on them first, and the person's decisions.
public enum PictureReview {
    /// Every picture of the room folder, in the order the sync sends them.
    public static func pictures(inRoomDirectory directory: URL) -> [ReviewPicture] {
        SyncManifest.files(forRoomDirectory: directory, deviceID: "review", projectID: UUID(), roomID: UUID())
            .filter { $0.kind.pictureKind != nil }
            .map { file in
                ReviewPicture(relativePath: file.relativePath, url: file.localURL, sha256: file.sha256, kind: file.kind,
                              turnDegrees: file.kind == .scanPicture ? turn(ofSidecarAt: file.localURL.deletingPathExtension().appendingPathExtension("json")) : 0)
            }
    }

    /// The pictures nobody has decided about yet.
    public static func waiting(inRoomDirectory directory: URL) -> [ReviewPicture] {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        return pictures(inRoomDirectory: directory).filter { book.decisions[$0.sha256] == nil }
    }

    /// The first marks: "stays" for a picture the check thinks shows people or has text, or one
    /// either look couldn't read; "send" for the others. A decision already made is kept. Writes
    /// what the looks found, so each picture is looked at once. The two are kept apart, so a book
    /// from before the text check still gets it. Task b110: what the look ahead in the background
    /// found is used as it is, also when it finds it while this screen looks.
    public static func firstMarks(for pictures: [ReviewPicture], directory: URL, checker: any SyncPeopleChecking, textChecker: any SyncTextChecking) async -> [String: PictureDecision] {
        var book = SyncPeopleBook.load(fromDirectory: directory)
        var marks: [String: PictureDecision] = [:]
        var found: [String: PictureLook] = [:]
        for picture in pictures {
            let sha = picture.sha256
            if PicturePrecheckRule.needsALook(sha256: sha, book: book), found[sha] == nil {
                // The look ahead may have got there meanwhile.
                book = SyncPeopleBook.load(fromDirectory: directory)
            }
            if let decided = book.decisions[sha] { marks[sha] = decided; continue }
            var look = found[sha] ?? PictureLook(verdict: book.verdicts[sha], textBoxes: book.textBoxCounts[sha])
            if look.verdict == nil || look.textBoxes == nil {
                look = await self.look(at: picture, known: look, checker: checker, textChecker: textChecker)
                found[sha] = look
            }
            marks[sha] = look.verdict == .noPeople && look.textBoxes == 0 ? .send : .stays
        }
        if !found.isEmpty {
            try? SyncPeopleBook.update(inDirectory: directory) { book in
                for (sha, look) in found { book.add(look, sha256: sha) }
            }
        }
        return marks
    }

    /// The checks a picture still needs, run on it. A check that throws leaves its answer nil.
    static func look(at picture: ReviewPicture, known: PictureLook, checker: any SyncPeopleChecking, textChecker: any SyncTextChecking) async -> PictureLook {
        var look = known
        if look.verdict == nil, let shows = try? await checker.showsPeople(imageAt: picture.url) {
            look.verdict = shows ? .showsPeople : .noPeople
        }
        if look.textBoxes == nil, let count = try? await textChecker.textBoxCount(imageAt: picture.url) {
            look.textBoxes = count
        }
        return look
    }

    /// Task b110: the look ahead in the background (`PicturePrecheckRule`). The checks look at each picture of the room
    /// nobody has decided about and that still needs a look, one at a time, and the book keeps what they found, so Check
    /// Pictures opens with the marks on. It never decides: every picture still waits for a person. `mayGoOn` is asked
    /// before each picture; when it says no, the pass ends and what it found so far is kept. Returns how many pictures
    /// it looked at.
    public static func lookAhead(inRoomDirectory directory: URL, checker: any SyncPeopleChecking, textChecker: any SyncTextChecking,
                                 mayGoOn: @Sendable () async -> Bool) async -> Int {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        let pictures = tiles(of: waiting(inRoomDirectory: directory)).filter { PicturePrecheckRule.needsALook(sha256: $0.sha256, book: book) }
        var looked = 0
        for picture in pictures {
            guard await mayGoOn() else { break }
            // The newest book: Done on the screen or the screen's own look may have come meanwhile.
            let latest = SyncPeopleBook.load(fromDirectory: directory)
            guard PicturePrecheckRule.needsALook(sha256: picture.sha256, book: latest) else { continue }
            let known = PictureLook(verdict: latest.verdicts[picture.sha256], textBoxes: latest.textBoxCounts[picture.sha256])
            let found = await look(at: picture, known: known, checker: checker, textChecker: textChecker)
            looked += 1
            try? SyncPeopleBook.update(inDirectory: directory) { $0.add(found, sha256: picture.sha256) }
        }
        return looked
    }

    /// The person tapped Done: their marks become the decisions.
    public static func record(_ decisions: [String: PictureDecision], directory: URL) throws {
        try SyncPeopleBook.update(inDirectory: directory) { book in
            book.decisions.merge(decisions) { _, new in new }
        }
    }

    /// Where the world's up points in the camera's picture, rounded to a quarter turn.
    static func turn(ofSidecarAt url: URL) -> Int {
        guard let data = try? Data(contentsOf: url),
              let sidecar = try? JSONCoding.decoder().decode(DatasetFrameSidecar.self, from: data),
              let m = sidecar.cameraTransform else { return 0 }
        let angle = atan2(Double(m.columns.0.y), Double(m.columns.1.y))
        let quarters = Int((-angle / (Double.pi / 2)).rounded())
        return ((quarters * 90) % 360 + 360) % 360
    }
}
