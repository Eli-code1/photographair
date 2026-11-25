import Foundation
import simd

/// The owner, 2026-10-27: "any photos with any people in them are not uploaded". The check on the
/// iPad (since task 84 RF-DETR's person detector, `PicturePersonRule`; before it Apple's Vision) can
/// miss part of a person (a foot, a hand, the edge of a shirt), so a person decides:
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
    private static let currentSchemaVersion = 2
    public var schemaVersion = Self.currentSchemaVersion
    public var verdicts: [String: SyncPeopleVerdict] = [:]
    public var decisions: [String: PictureDecision] = [:]
    /// How many word boxes the text check counted in each picture. A count only, never the words.
    public var textBoxCounts: [String: Int] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard (1...Self.currentSchemaVersion).contains(version) else {
            throw PersistenceError.unsupportedSchemaVersion(found: version, file: Self.fileName)
        }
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

    /// Fix round 1 (review M3): nil when the file is there but can't be read or decoded just now; an empty book when
    /// there is none yet.
    public static func loadIfReadable(fromDirectory directory: URL) -> SyncPeopleBook? {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return SyncPeopleBook() }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONCoding.decoder().decode(SyncPeopleBook.self, from: data)
    }

    public struct Unreadable: Error {}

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

    /// Preserves the existing decisions if the book cannot be read.
    public static func update(inDirectory directory: URL, _ change: (inout SyncPeopleBook) -> Void) throws {
        try writeLock.withLock {
            guard var book = loadIfReadable(fromDirectory: directory) else {
                throw Unreadable()
            }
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
        var approvals: [String: String] = [:]
        var checkedPhotos: [String: String] = [:]
        for file in manifest where file.kind.pictureKind != nil {
            let sidecar = withSidecar.contains(file.kind) ? sidecarPath(of: file.relativePath) : nil
            if book.lets(sha256: file.sha256) {
                approvals[file.relativePath] = file.sha256
                if let sidecar { approvals[sidecar] = file.sha256 }
                if file.kind == .photo { checkedPhotos[file.relativePath] = file.sha256 }
            } else {
                stays.insert(file.relativePath)
                if let sidecar { stays.insert(sidecar) }
            }
        }
        let pictures = manifest.filter { $0.kind.pictureKind != nil && stays.contains($0.relativePath) }.count
        let ready = manifest.filter { !stays.contains($0.relativePath) }
        return (ready.compactMap { file in
            if file.relativePath == "annotations.json" {
                return checkedAnnotations(file, photoHashes: checkedPhotos, directory: directory)
            }
            guard let hash = approvals[file.relativePath] else { return file }
            var approved = file
            approved.pictureApproval = .init(directory: directory, hashes: [hash])
            return approved
        }, pictures)
    }

    private static func checkedAnnotations(_ file: SyncFile, photoHashes: [String: String], directory: URL) -> SyncFile? {
        guard var annotations = try? file.annotationsForRows() else { return nil }
        annotations.photos.removeAll { photoHashes[$0.relativePath] == nil }
        let checkedIDs = Set(annotations.photos.map(\.id))
        for index in annotations.hvac.indices {
            if let reference = annotations.hvac[index].referencePhotoID, !checkedIDs.contains(reference) {
                annotations.hvac[index].referencePhotoID = nil
            }
        }
        guard let data = try? JSONCoding.encoder().encode(annotations) else { return nil }
        var upload = file
        let requiredApprovals = Set(annotations.photos.compactMap { photoHashes[$0.relativePath] })
        if !requiredApprovals.isEmpty {
            upload.pictureApproval = .init(directory: directory, hashes: requiredApprovals)
        }
        upload.setUploadData(data)
        let folder = (file.labKeyPath as NSString).deletingLastPathComponent
        upload.labKeyPath = folder + "/" + SyncManifest.labFileName(for: file.relativePath, sha256: upload.sha256)
        return upload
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
    public static func pictures(inRoomDirectory directory: URL, hashes: PictureHashCache = PictureHashCache()) -> [ReviewPicture] {
        pictureFiles(inRoomDirectory: directory).compactMap { file in
            guard !Task.isCancelled, let sha256 = hashes.hash(of: file.url) else { return nil }
            let degrees = file.kind == .scanPicture ? turn(ofSidecarAt: file.url.deletingPathExtension().appendingPathExtension("json")) : 0
            return ReviewPicture(relativePath: file.relativePath, url: file.url, sha256: sha256, kind: file.kind, turnDegrees: degrees)
        }
    }

    /// The pictures nobody has decided about yet.
    public static func waiting(inRoomDirectory directory: URL, hashes: PictureHashCache = PictureHashCache()) -> [ReviewPicture] {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        return pictures(inRoomDirectory: directory, hashes: hashes).filter { book.decisions[$0.sha256] == nil }
    }

    /// Available suggestions at opening. A known person or text still matters when the other check is pending.
    public static func cachedMarks(for pictures: [ReviewPicture], directory: URL) -> [String: PictureDecision] {
        cachedMarks(for: pictures, book: SyncPeopleBook.load(fromDirectory: directory))
    }

    /// The same, from a book already read.
    public static func cachedMarks(for pictures: [ReviewPicture], book: SyncPeopleBook) -> [String: PictureDecision] {
        var marks: [String: PictureDecision] = [:]
        for picture in pictures {
            let sha = picture.sha256
            if let decision = book.decisions[sha] {
                marks[sha] = decision
            } else if book.verdicts[sha] == .showsPeople || (book.textBoxCounts[sha] ?? 0) > 0 {
                marks[sha] = .stays
            } else if book.verdicts[sha] == .noPeople && book.textBoxCounts[sha] == 0 {
                marks[sha] = .send
            }
        }
        return marks
    }

    /// The first marks: "stays" for a picture the check thinks shows people or has text, or one
    /// either look couldn't read; "send" for the others. A decision already made is kept. Writes
    /// what the looks found, so each picture is looked at once. The two are kept apart, so a book
    /// from before the text check still gets it. Task b110: what the look ahead in the background
    /// found is used as it is, also when it finds it while this screen looks.
    ///
    /// Task 88: a picture in `skipping` (no check could read it this launch, `PicturePrecheck`) stays without a second
    /// try, so the screen opens ready.
    public static func firstMarks(
        for pictures: [ReviewPicture], directory: URL, checker: any SyncPeopleChecking, textChecker: any SyncTextChecking,
        skipping: Set<String> = [],
        onMark: @Sendable (String, PictureDecision) async -> Bool = { _, _ in true }
    ) async -> [String: PictureDecision] {
        var book = SyncPeopleBook.load(fromDirectory: directory)
        var marks: [String: PictureDecision] = [:]
        var found: [String: PictureLook] = [:]
        for picture in pictures {
            guard !Task.isCancelled else { break }
            let sha = picture.sha256
            if PicturePrecheckRule.needsALook(sha256: sha, book: book), found[sha] == nil {
                // The look ahead may have got there meanwhile.
                book = SyncPeopleBook.load(fromDirectory: directory)
            }
            let mark: PictureDecision
            if let decided = book.decisions[sha] {
                mark = decided
            } else if skipping.contains(sha), found[sha] == nil, !PicturePrecheckRule.hasItsAnswer(sha256: sha, book: book) {
                mark = markWithoutAnAnswer
            } else {
                var look = found[sha] ?? PictureLook(verdict: book.verdicts[sha], textBoxes: book.textBoxCounts[sha])
                if look.verdict == nil || look.textBoxes == nil {
                    look = await self.look(at: picture, known: look, checker: checker, textChecker: textChecker,
                                           stopOnHold: true)
                    found[sha] = look
                }
                mark = look.verdict == .noPeople && look.textBoxes == 0 ? .send : .stays
            }
            guard !Task.isCancelled, await onMark(sha, mark) else { break }
            marks[sha] = mark
        }
        if !found.isEmpty {
            try? SyncPeopleBook.update(inDirectory: directory) { book in
                for (sha, look) in found { book.add(look, sha256: sha) }
            }
        }
        return marks
    }

    /// The checks a picture still needs, run on it. A check that throws leaves its answer nil.
    static func look(at picture: ReviewPicture, known: PictureLook, checker: any SyncPeopleChecking,
                     textChecker: any SyncTextChecking, stopOnHold: Bool = false) async -> PictureLook {
        var look = known
        if stopOnHold && (look.verdict == .showsPeople || (look.textBoxes ?? 0) > 0) { return look }
        if look.verdict == nil, let shows = try? await checker.showsPeople(imageAt: picture.url) {
            look.verdict = shows ? .showsPeople : .noPeople
        }
        // Deliver a finished hold before the foreground timer can interrupt the text check. Task 88: a people check
        // that couldn't answer keeps the picture on the iPad whatever the text check says, so the screen skips it.
        if stopOnHold && look.verdict != .noPeople { return look }
        if !Task.isCancelled, look.textBoxes == nil, let count = try? await textChecker.textBoxCount(imageAt: picture.url) {
            look.textBoxes = count
        }
        return look
    }

    /// One picture file of the room, as Check Pictures lists it, without reading it.
    public struct PictureFile: Sendable, Equatable {
        public let relativePath: String
        public let url: URL
        public let kind: SyncFileKind
    }

    /// Fix round 1 (review I1): the room's pictures by their folders only (the answered pictures and the scan pictures
    /// with their sidecars, the photos), the same set as `pictures(inRoomDirectory:)` but without reading or hashing
    /// anything, and never the world map, the model or the room's other files.
    public static func pictureFiles(inRoomDirectory directory: URL) -> [PictureFile] {
        guard SyncManifest.isDirectory(directory) else { return [] }
        var files: [PictureFile] = []
        func paired(_ kind: SyncFileKind) {
            let folder = directory.appendingPathComponent(kind.folder, isDirectory: true)
            let names = SyncManifest.regularFileNames(in: folder)
            let pictures = Set(names.filter { $0.hasSuffix(".jpg") }.map { String($0.dropLast(4)) })
            let sidecars = Set(names.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
            for stem in pictures.intersection(sidecars).sorted() {
                files.append(PictureFile(relativePath: kind.folder + "/" + stem + ".jpg", url: folder.appendingPathComponent(stem + ".jpg"), kind: kind))
            }
        }
        paired(.answeredPicture)
        let photos = directory.appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
        for name in SyncManifest.regularFileNames(in: photos) {
            files.append(PictureFile(relativePath: StoreFileNaming.photosFolder + "/" + name, url: photos.appendingPathComponent(name), kind: .photo))
        }
        paired(.scanPicture)
        return files
    }

    /// What a pass of the look ahead did in one room.
    public struct LookAheadResult: Sendable, Equatable {
        /// Pictures the checks looked at.
        public var looked = 0
        /// Pictures no check could read: the next pass of this launch skips them (review M5). The book keeps no answer, so
        /// Check Pictures still looks and keeps them on the iPad.
        public var failed: Set<String> = []
        /// `mayGoOn` said no, so the pass ends.
        public var stopped = false
    }

    /// Task b110: the look ahead in the background (`PicturePrecheckRule`). The checks look at each picture of the room
    /// nobody has decided about and that still needs a look, one at a time, and the book keeps what they found, so Check
    /// Pictures opens with the marks on. It never decides: every picture still waits for a person.
    ///
    /// Fix round 1 (review I1, M3, M4): `mayGoOn` is asked before the room and before each picture, before its file is
    /// read; when it says no, the pass ends and what it found so far is kept. Only the picture folders are listed, and
    /// `hashes` keeps each picture's hash by its size and change date, so a room with nothing new costs a listing. A
    /// book that can't be read is left alone, and an answer is dropped when the file changed during its look.
    ///
    /// Task 88: `onLooked` hears each picture looked at (its hash, and true when no check could read it), so the places
    /// that open Review Pictures can count down.
    public static func lookAhead(inRoomDirectory directory: URL, checker: any SyncPeopleChecking, textChecker: any SyncTextChecking,
                                 hashes: PictureHashCache = PictureHashCache(), skipping: Set<String> = [],
                                 onLooked: @Sendable (String, Bool) async -> Void = { _, _ in },
                                 mayGoOn: @Sendable () async -> Bool) async -> LookAheadResult {
        var result = LookAheadResult()
        guard await mayGoOn() else { result.stopped = true; return result }
        guard var book = SyncPeopleBook.loadIfReadable(fromDirectory: directory) else { return result }
        var seen: Set<String> = []
        for file in pictureFiles(inRoomDirectory: directory) {
            guard await mayGoOn() else { result.stopped = true; break }
            guard let stamp = hashes.stamp(of: file.url), let sha = hashes.hash(of: file.url),
                  seen.insert(sha).inserted, !skipping.contains(sha),
                  PicturePrecheckRule.needsALook(sha256: sha, book: book) else { continue }
            // The newest book: Done on the screen or the screen's own look may have come meanwhile.
            guard let latest = SyncPeopleBook.loadIfReadable(fromDirectory: directory) else { break }
            book = latest
            guard PicturePrecheckRule.needsALook(sha256: sha, book: book) else { continue }
            let picture = ReviewPicture(relativePath: file.relativePath, url: file.url, sha256: sha, kind: file.kind, turnDegrees: 0)
            let known = PictureLook(verdict: book.verdicts[sha], textBoxes: book.textBoxCounts[sha])
            let found = await look(at: picture, known: known, checker: checker, textChecker: textChecker)
            result.looked += 1
            // The bytes looked at must be the bytes hashed.
            guard hashes.stamp(of: file.url) == stamp else { continue }
            let failed = found.verdict == nil || found.textBoxes == nil
            if failed { result.failed.insert(sha) }
            guard found != known else {
                await onLooked(sha, failed)
                continue
            }
            do {
                try SyncPeopleBook.update(inDirectory: directory) { $0.add(found, sha256: sha) }
            } catch {
                break
            }
            await onLooked(sha, failed)
        }
        return result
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
