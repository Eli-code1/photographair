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

    /// The one send decision: a person looked at this picture and left it as "can go". The sync asks
    /// this, and so does the zip of Share pictures for research while the person sends to the lab.
    public func lets(sha256: String) -> Bool {
        decisions[sha256] == .send
    }

    /// A person marked this picture to stay here. An export reads this: a picture nobody has decided about
    /// still goes in one, which is the person's own record, and they choose where it goes. So does
    /// the zip of Share pictures for research for someone not sending (`PictureShareRule`).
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
    /// from before the text check still gets it.
    public static func firstMarks(for pictures: [ReviewPicture], directory: URL, checker: any SyncPeopleChecking, textChecker: any SyncTextChecking) async -> [String: PictureDecision] {
        var book = SyncPeopleBook.load(fromDirectory: directory)
        var marks: [String: PictureDecision] = [:]
        var changed = false
        for picture in pictures {
            if let decided = book.decisions[picture.sha256] { marks[picture.sha256] = decided; continue }
            var verdict = book.verdicts[picture.sha256]
            if verdict == nil, let shows = try? await checker.showsPeople(imageAt: picture.url) {
                verdict = shows ? .showsPeople : .noPeople
                book.verdicts[picture.sha256] = verdict
                changed = true
            }
            var textBoxes = book.textBoxCounts[picture.sha256]
            if textBoxes == nil, let count = try? await textChecker.textBoxCount(imageAt: picture.url) {
                textBoxes = count
                book.textBoxCounts[picture.sha256] = count
                changed = true
            }
            marks[picture.sha256] = verdict == .noPeople && textBoxes == 0 ? .send : .stays
        }
        if changed { try? book.save(toDirectory: directory) }
        return marks
    }

    /// The person tapped Done: their marks become the decisions.
    public static func record(_ decisions: [String: PictureDecision], directory: URL) throws {
        var book = SyncPeopleBook.load(fromDirectory: directory)
        book.decisions.merge(decisions) { _, new in new }
        try book.save(toDirectory: directory)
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
