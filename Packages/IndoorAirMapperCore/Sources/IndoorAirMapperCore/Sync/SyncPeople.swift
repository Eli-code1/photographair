import Foundation
import simd

/// The owner, 2026-10-27: "any photos with any people in them are not uploaded". The check on the
/// iPad (since task 84 RF-DETR's person detector, `PicturePersonRule`; before it Apple's Vision) can
/// miss part of a person (a foot, a hand, the edge of a shirt), so a person decides:
/// a picture of a room (a photo, a scan picture, an answered picture) goes to the lab only once
/// someone has looked at it on the room's Check pictures screen and tapped Done. Task 107 (the owner, 2026-11-25): every
/// picture starts marked to upload, and only one the check on the iPad flags (a person or writing) starts marked "stays";
/// the person can change any mark. A picture nobody has looked at yet waits on the iPad; one marked "stays" never leaves
/// it. Nothing about a picture that waits or stays goes to the lab.
public protocol SyncPeopleChecking: Sendable {
    /// True when the picture shows a person or a face. Throws when the picture can't be read.
    func showsPeople(imageAt url: URL) async throws -> Bool
}

/// Task 102: what a people check throws when its model isn't there yet (still loading, or failed and to be tried
/// again). Not the picture's fault: the picture keeps no answer and is looked at again, and it never counts as a
/// picture no check could read. Build 97 counted all 56 of Eli's pictures that way.
public struct PeopleCheckNotReady: Error, Sendable, Equatable {
    public init() {}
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
    /// Task 88 (bughunt-pictures-sync.md, item 1): the pictures whose decision a person made with their own tap on
    /// Review Pictures (a tile or the preview's buttons), not a mark the screen put on by itself. Build 96 and before
    /// didn't keep this, so an older book reads as nobody having tapped anything.
    public var chosenByThePerson: Set<String> = []
    /// Task 88 (code audit H3, SYNC-10): how many looks the text check made for the counts in `textBoxCounts`. A book
    /// from before (three looks) reads as 3; a zero count from then is dropped for a picture still waiting, so it is
    /// read again with all four.
    public var textCheckLooks = PictureLooks.quarterTurns.count
    /// Task 94 (code audit SYNC-10): which people check gave the answers in `verdicts`: 1 Apple's Vision requests (until
    /// build 95), 2 RF-DETR (build 96 on). A book that says nothing reads as 1, so its answers are read again once:
    /// build 96's own RF-DETR answers among them, and a dev copy's of build-2 from before this number.
    public static let currentPeopleCheckModel = 2
    public var peopleCheckModel = Self.currentPeopleCheckModel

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
        if let chosen = try container.decodeIfPresent(Set<String>.self, forKey: .chosenByThePerson) {
            chosenByThePerson = chosen
        } else {
            // Task 88, Eli's choice ("Ask again"): a book of build 96 or before can't tell a tap from a default, so a
            // "send" the checks don't back up becomes undecided. The picture shows again in Review Pictures with its
            // check marks on, and the person decides once more. A "stays" is never undone. Saved with the next change.
            chosenByThePerson = []
            for (sha, decision) in decisions where decision == .send && !checksFoundNothing(sha256: sha) {
                decisions[sha] = nil
            }
        }
        // Task 107: a flag on a "send" nobody tapped holds it (as `add` does), before an older check's answer is dropped
        // below and the picture would read as unchecked, so marked to upload.
        for (sha, decision) in decisions where decision == .send && !chosenByThePerson.contains(sha) && checksFlagged(sha256: sha) {
            decisions[sha] = .stays
        }
        let model = try container.decodeIfPresent(Int.self, forKey: .peopleCheckModel) ?? 1
        if model < Self.currentPeopleCheckModel {
            // Task 94 (code audit SYNC-10): an older check's answer is read again by today's for a picture still waiting
            // and for a "send" nobody tapped; a "stays", or the person's own tap, keeps it.
            verdicts = verdicts.filter { sha, _ in decisions[sha] == .stays || chosenByThePerson.contains(sha) }
        }
        peopleCheckModel = Self.currentPeopleCheckModel
        let looks = try container.decodeIfPresent(Int.self, forKey: .textCheckLooks) ?? 3
        if looks < PictureLooks.quarterTurns.count {
            // Review C: an older "send" too, so it goes only after the four-look read (a "stays" never goes anyway).
            textBoxCounts = textBoxCounts.filter { sha, count in count > 0 || decisions[sha] == .stays }
        }
        textCheckLooks = PictureLooks.quarterTurns.count
    }

    /// The one send decision: a person looked at this picture and left it as "can go". The sync and
    /// the zip of Share pictures for research both ask this.
    ///
    /// Task 88 (bughunt-pictures-sync.md, item 1): a send decision is not enough by itself: a check that found a person
    /// or text holds the picture unless the person tapped this picture and allowed it.
    ///
    /// Task 107, the owner's decision of 2026-11-25 ("the default for a picture is uploaded to LabKey, and only if the
    /// model flags it is it marked to not be uploaded"): a "send" Done saved goes when no check flagged the picture, also
    /// while a check hasn't answered (until then it needed both checks to find nothing). A flag that comes before it
    /// uploads still holds it (`add`).
    public func lets(sha256: String) -> Bool {
        guard decisions[sha256] == .send else { return false }
        return chosenByThePerson.contains(sha256) || !checksFlagged(sha256: sha256)
    }

    /// Task 88: both checks answered, and neither found a person or text.
    public func checksFoundNothing(sha256: String) -> Bool {
        verdicts[sha256] == .noPeople && textBoxCounts[sha256] == 0
    }

    /// Task 107: the people check found a person or the text check found writing. The one thing that marks a picture to
    /// stay on this iPad by itself (`PictureReview.defaultMark`).
    public func checksFlagged(sha256: String) -> Bool {
        Self.flags(verdict: verdicts[sha256], textBoxes: textBoxCounts[sha256])
    }

    /// Task 107: what the checks found holds a picture: a person, or at least one word box.
    static func flags(verdict: SyncPeopleVerdict?, textBoxes: Int?) -> Bool {
        verdict == .showsPeople || (textBoxes ?? 0) > 0
    }

    /// Task 88: a decision nothing more can change: the picture stays, the person tapped it, or both checks confirmed a
    /// "send". Task 107: a "send" saved before its checks answered may go (`lets`) but doesn't stand yet, so the look ahead
    /// still checks it and a late flag can hold it.
    public func decisionStands(sha256: String) -> Bool {
        switch decisions[sha256] {
        case .stays?: return true
        case .send?: return chosenByThePerson.contains(sha256) || checksFoundNothing(sha256: sha256)
        case nil: return false
        }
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

    /// Task 94 (code audit SYNC-17, review finding 1): the same as `update`, but a book that is there and can't be
    /// decoded (damaged, or written by a newer build) is copied aside as `people-check.unreadable-<time>.json` and a new
    /// one is started with every "stays" of the old one, and their taps, so a "stays" is never undone. A file that can't
    /// be read just now throws `Unreadable` as `update` does, and nothing is set aside. Returns the set-aside copy, nil
    /// when the book was read as it is.
    @discardableResult
    public static func updateSettingAsideIfUndecodable(inDirectory directory: URL, _ change: (inout SyncPeopleBook) -> Void) throws -> URL? {
        try writeLock.withLock {
            let url = directory.appendingPathComponent(fileName)
            var book = SyncPeopleBook()
            var setAside: URL?
            if FileManager.default.fileExists(atPath: url.path) {
                guard let data = try? Data(contentsOf: url) else { throw Unreadable() }
                if let read = try? JSONCoding.decoder().decode(SyncPeopleBook.self, from: data) {
                    book = read
                } else {
                    let kept = staysKept(inUndecodable: data)
                    for sha in kept.stays { book.decisions[sha] = .stays }
                    book.chosenByThePerson = kept.tapped
                    let aside = try copyAside(data, inDirectory: directory)
                    setAside = aside
                }
            }
            change(&book)
            do {
                try book.save(toDirectory: directory)
            } catch {
                // The old book is still in its place, so the copy isn't needed.
                if let setAside { try? FileManager.default.removeItem(at: setAside) }
                throw error
            }
            return setAside
        }
    }

    /// The "stays" decisions of a book this build can't decode, and which of them the person tapped. A book that is JSON
    /// (a newer build's) is read by its keys; a damaged one is searched for `"<hash>": "stays"`, so whatever of it is
    /// still there counts.
    static func staysKept(inUndecodable data: Data) -> (stays: Set<String>, tapped: Set<String>) {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let decisions = object["decisions"] as? [String: Any] ?? [:]
            let stays = Set(decisions.compactMap { sha, value in value as? String == PictureDecision.stays.rawValue ? sha : nil })
            let chosen = Set((object["chosenByThePerson"] as? [Any] ?? []).compactMap { $0 as? String })
            return (stays, stays.intersection(chosen))
        }
        let text = String(decoding: data, as: UTF8.self)
        let stays = Set(matches(of: #""([^"\\]+)"\s*:\s*"stays""#, in: text))
        var chosen: Set<String> = []
        for list in matches(of: #""chosenByThePerson"\s*:\s*\[([^\]]*)"#, in: text) {
            chosen.formUnion(matches(of: #""([^"\\]+)""#, in: list))
        }
        return (stays, stays.intersection(chosen))
    }

    /// The first group of each match.
    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    private static func copyAside(_ data: Data, inDirectory directory: URL) throws -> URL {
        let stem = "people-check.unreadable-\(Int(Date().timeIntervalSince1970))"
        var aside = directory.appendingPathComponent(stem + ".json")
        var number = 2
        while FileManager.default.fileExists(atPath: aside.path) {
            aside = directory.appendingPathComponent("\(stem)-\(number).json")
            number += 1
        }
        try data.write(to: aside, options: .withoutOverwriting)
        return aside
    }

    /// What the checks found, added where the book has nothing yet. It never lets a picture go. Task 107: a flag on a
    /// picture Done saved for upload by default (nobody tapped it) switches it to stay on this iPad, so a late flag holds
    /// it before it uploads; the person's own tap keeps their choice.
    mutating func add(_ found: PictureLook, sha256: String) {
        if verdicts[sha256] == nil, let verdict = found.verdict { verdicts[sha256] = verdict }
        if textBoxCounts[sha256] == nil, let boxes = found.textBoxes { textBoxCounts[sha256] = boxes }
        if decisions[sha256] == .send, !chosenByThePerson.contains(sha256), checksFlagged(sha256: sha256) {
            decisions[sha256] = .stays
        }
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

    /// Task 107, the owner's decision of 2026-11-25: "the default for a picture is uploaded to LabKey, and only if the
    /// model flags it is it marked to not be uploaded." The one rule for the mark a picture starts with: "stays" when the
    /// people check found a person or the text check found writing, "send" for every other picture, also one whose checks
    /// haven't finished and one no check could read. A person's own tap, Select All and Deselect All win over it.
    public static func defaultMark(sha256: String, book: SyncPeopleBook) -> PictureDecision {
        book.checksFlagged(sha256: sha256) ? .stays : .send
    }

    /// The marks at opening: a decision already made, else the default mark (`defaultMark`), so every picture has one.
    public static func cachedMarks(for pictures: [ReviewPicture], directory: URL) -> [String: PictureDecision] {
        cachedMarks(for: pictures, book: SyncPeopleBook.load(fromDirectory: directory))
    }

    /// The same, from a book already read.
    public static func cachedMarks(for pictures: [ReviewPicture], book: SyncPeopleBook) -> [String: PictureDecision] {
        var marks: [String: PictureDecision] = [:]
        for picture in pictures {
            let sha = picture.sha256
            marks[sha] = book.decisions[sha] ?? defaultMark(sha256: sha, book: book)
        }
        return marks
    }

    /// The first marks: "stays" for a picture the check thinks shows people or has text, "send" for the others (task 107:
    /// also one either look couldn't read, `defaultMark`). A decision already made is kept. Writes
    /// what the looks found, so each picture is looked at once. The two are kept apart, so a book
    /// from before the text check still gets it. Task b110: what the look ahead in the background
    /// found is used as it is, also when it finds it while this screen looks.
    ///
    /// Task 88: a picture in `skipping` (no check could read it this launch, `PicturePrecheck`) gets its mark without a
    /// second try, so the screen opens ready (task 107: marked to upload).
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
                mark = defaultMark(sha256: sha, book: book)
            } else {
                var look = found[sha] ?? PictureLook(verdict: book.verdicts[sha], textBoxes: book.textBoxCounts[sha])
                if look.verdict == nil || look.textBoxes == nil {
                    let known = look
                    look = await self.look(at: picture, known: look, checker: checker, textChecker: textChecker,
                                           stopOnHold: true)
                    found[sha] = look
                    // Task 88: kept as it is found, so a Done while the screen still checks sees it.
                    if look != known {
                        let answer = look
                        try? SyncPeopleBook.update(inDirectory: directory) { $0.add(answer, sha256: sha) }
                    }
                }
                mark = SyncPeopleBook.flags(verdict: look.verdict, textBoxes: look.textBoxes) ? .stays : .send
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
        await lookNotingTheModel(at: picture, known: known, checker: checker, textChecker: textChecker, stopOnHold: stopOnHold).look
    }

    /// The same, and (task 102) whether the people check only waited for its model (`PeopleCheckNotReady`).
    static func lookNotingTheModel(at picture: ReviewPicture, known: PictureLook, checker: any SyncPeopleChecking,
                                   textChecker: any SyncTextChecking, stopOnHold: Bool = false) async -> (look: PictureLook, modelNotReady: Bool) {
        var look = known
        var modelNotReady = false
        if stopOnHold && (look.verdict == .showsPeople || (look.textBoxes ?? 0) > 0) { return (look, false) }
        if look.verdict == nil {
            do {
                look.verdict = try await checker.showsPeople(imageAt: picture.url) ? .showsPeople : .noPeople
            } catch is PeopleCheckNotReady {
                modelNotReady = true
            } catch {}
        }
        // Deliver a finished hold before the foreground timer can interrupt the text check. Task 107: a people check that
        // couldn't answer no longer holds the picture, so the text check still looks for writing.
        if stopOnHold && look.verdict == .showsPeople { return (look, modelNotReady) }
        if !Task.isCancelled, look.textBoxes == nil, let count = try? await textChecker.textBoxCount(imageAt: picture.url) {
            look.textBoxes = count
        }
        return (look, modelNotReady)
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
        /// Check Pictures still looks (task 107: and marks them to upload).
        public var failed: Set<String> = []
        /// Task 102: pictures whose people check only waited for its model. Not failures: the next pass looks again.
        public var waitingForTheModel: Set<String> = []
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
            let (found, modelNotReady) = await lookNotingTheModel(at: picture, known: known, checker: checker, textChecker: textChecker)
            result.looked += 1
            // The bytes looked at must be the bytes hashed.
            guard hashes.stamp(of: file.url) == stamp else { continue }
            // Task 102: a people check that only waited for its model is not a picture no check could read.
            let failed = (found.verdict == nil && !modelNotReady) || found.textBoxes == nil
            if failed { result.failed.insert(sha) } else if found.verdict == nil { result.waitingForTheModel.insert(sha) }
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

    /// Decisions a person made, each one by their own tap: every key is recorded as tapped (`chosenByThePerson`), so a
    /// "send" here goes whatever the checks say. Review F: named so no caller saves marks through it by mistake; Review
    /// Pictures' Done records with `record(_ done:directory:)`, which tells a tap from a mark. Today only the check
    /// against the lab's made-up pictures and the tests use it.
    public static func recordAsTapped(_ decisions: [String: PictureDecision], directory: URL) throws {
        try SyncPeopleBook.update(inDirectory: directory) { book in
            book.decisions.merge(decisions) { _, new in new }
            book.chosenByThePerson.formUnion(decisions.keys)
        }
    }

    /// Task 88 (bughunt-pictures-sync.md, item 1): what Done records.
    public struct Done: Equatable, Sendable {
        public var decisions: [String: PictureDecision]
        /// The pictures the person tapped themselves.
        public var chosenByThePerson: Set<String>
        /// Task 107: of the pictures nobody tapped, the ones saved for upload before both checks answered (a count for the
        /// flight recorder). The look ahead still checks them, and a flag that comes before they upload holds them.
        public var sentBeforeTheirChecks: Int

        public init(decisions: [String: PictureDecision], chosenByThePerson: Set<String>, sentBeforeTheirChecks: Int = 0) {
            self.decisions = decisions
            self.chosenByThePerson = chosenByThePerson
            self.sentBeforeTheirChecks = sentBeforeTheirChecks
        }
    }

    /// Done records the person's own taps, and for every other picture its default mark from the newest book
    /// (`defaultMark`, task 107: "send" unless a check flagged it, so an answer that came after the screen last drew it
    /// counts when it holds the picture). Review D: a tile the grid showed as "Stays" is never saved as "send" here.
    public static func done(tiles: [String], shown: [String: PictureDecision], tapped: Set<String>, book: SyncPeopleBook) -> Done {
        var decisions: [String: PictureDecision] = [:]
        var chosen: Set<String> = []
        var early = 0
        for sha in tiles {
            if tapped.contains(sha) {
                decisions[sha] = shown[sha] ?? markWithoutAnAnswer
                chosen.insert(sha)
            } else {
                let mark: PictureDecision = shown[sha] == .stays ? .stays : defaultMark(sha256: sha, book: book)
                decisions[sha] = mark
                if mark == .send, !book.checksFoundNothing(sha256: sha) { early += 1 }
            }
        }
        return Done(decisions: decisions, chosenByThePerson: chosen, sentBeforeTheirChecks: early)
    }

    /// Task 102 (review should-fix 2): the notice over the grid ("The iPad didn't finish checking some pictures...") shows
    /// once the 5 seconds are up or the screen's own check ended, while a picture nobody tapped has no answer, and goes
    /// once every one has.
    public static func showsUnfinishedNotice(timeIsUp: Bool, checkEnded: Bool, withoutAnAnswer: Int) -> Bool {
        (timeIsUp || checkEnded) && withoutAnAnswer > 0
    }

    /// Task 102: the tiles whose checks have no answer yet (shown as not checked over the grid once the screen looked).
    public static func withoutAnAnswer(tiles: [String], book: SyncPeopleBook) -> Set<String> {
        Set(tiles.filter { book.decisions[$0] == nil && checkedMark(sha256: $0, book: book) == nil })
    }

    /// The mark of the picture's finished checks, nil while an answer is missing (a flag is an answer at once). Task 107:
    /// the grid shows a picture with no answer yet as marked to upload, and a late flag changes a mark nobody tapped.
    static func checkedMark(sha256 sha: String, book: SyncPeopleBook) -> PictureDecision? {
        if book.checksFlagged(sha256: sha) { return .stays }
        return book.checksFoundNothing(sha256: sha) ? .send : nil
    }

    /// Task 94 (code audit SYNC-17): a book that can't be decoded (damaged, or written by a newer build) is set aside under
    /// another name and a new one is started, so Done doesn't fail for good. Review finding 1: the new book keeps every
    /// "stays" of the old one, and a book that can't be read just now throws as before. Returns where it was set aside,
    /// nil when the book was read as it is. A new book lets nothing go that a person hasn't decided again.
    ///
    /// A "stays" is never undone by a mark: only the person's own tap at this Done changes it.
    @discardableResult
    public static func record(_ done: Done, directory: URL) throws -> URL? {
        guard !done.decisions.isEmpty else { return nil }
        return try SyncPeopleBook.updateSettingAsideIfUndecodable(inDirectory: directory) { book in
            for (sha, decision) in done.decisions {
                let tapped = done.chosenByThePerson.contains(sha)
                if !tapped && book.decisions[sha] == .stays { continue }
                book.decisions[sha] = decision
                if tapped { book.chosenByThePerson.insert(sha) } else { book.chosenByThePerson.remove(sha) }
            }
        }
    }

    /// The flight recorder's line at Done: counts only.
    public static func doneLine(_ done: Done) -> String {
        let stays = done.decisions.values.filter { $0 == .stays }.count
        let send = done.decisions.values.filter { $0 == .send }.count
        return "picture marks saved: stays=\(stays) send=\(send) chosenByThePerson=\(done.chosenByThePerson.count) sentBeforeTheirChecks=\(done.sentBeforeTheirChecks)"
    }

    /// Task 88: the grid's marks and the person's taps. Review E: a tap made while its picture had no answer yet is
    /// remembered apart, so a hold that comes later shows on the grid before Done.
    public struct GridMarks: Equatable, Sendable {
        public var marks: [String: PictureDecision]
        /// The pictures the person tapped (a tile or the preview's buttons).
        public var tapped: Set<String> = []
        /// Of those, the ones tapped before their checks had answered.
        public var tappedBeforeAnAnswer: Set<String> = []

        public init(marks: [String: PictureDecision]) {
            self.marks = marks
        }

        /// The person's tap: it decides, and it's remembered as made before an answer when the book has none yet.
        public mutating func tap(_ sha: String, to decision: PictureDecision, book: SyncPeopleBook) {
            marks[sha] = decision
            tapped.insert(sha)
            if checkedMark(sha256: sha, book: book) == nil { tappedBeforeAnAnswer.insert(sha) } else { tappedBeforeAnAnswer.remove(sha) }
        }

        /// Task 102: Select All or Deselect All, the person's own tap on every picture (`allButton`).
        public mutating func setAll(by button: AllButton, tiles: [String], book: SyncPeopleBook) {
            for sha in tiles { tap(sha, to: button.decision, book: book) }
        }
    }

    /// Task 102, Eli on 2026-11-25: "Select all should mark every one as stays on this iPad. Deselect all should remove
    /// marks from everything making it available to upload." And: "No clearing one at a time. We have approval for this."
    /// A picture marked to stay on this iPad is the selected one on the grid.
    public enum AllButton: Equatable, Sendable {
        case selectAll, deselectAll

        /// What a tap marks every picture with. No exceptions: Deselect All also clears the marks the checks set for a
        /// person or writing, and Select All keeps the pictures without an answer too (the owner's decisions of
        /// 2026-11-25, docs/SYNC.md).
        public var decision: PictureDecision {
            switch self {
            case .selectAll: return .stays
            case .deselectAll: return .send
            }
        }
    }

    /// Task 102: the one button over the grid, as in Photos: Deselect All while any picture is marked to stay on this
    /// iPad, Select All when none is (task 107: a picture without a mark shows as marked to upload).
    public static func allButton(tiles: [String], marks: [String: PictureDecision]) -> AllButton {
        tiles.contains { (marks[$0] ?? markWithoutAnAnswer) == .stays } ? .deselectAll : .selectAll
    }

    /// Task 88: the screen's marks with the answers the checks have found since (the look ahead, or the screen's own
    /// check): a picture the person tapped keeps their mark, every other picture with an answer shows it, and one
    /// without an answer keeps what it had (task 107: marked to upload). Review E: a picture tapped to "send" before its answer,
    /// whose answer then holds it (a person or text), shows the lock again and that tap is forgotten once, so the person
    /// sees the check's mark before Done; a tap after that decides.
    public static func marksWithNewAnswers(_ grid: GridMarks, tiles: [ReviewPicture], book: SyncPeopleBook) -> GridMarks {
        var result = grid
        for tile in tiles {
            let sha = tile.sha256
            guard let checked = checkedMark(sha256: sha, book: book) else { continue }
            if result.tappedBeforeAnAnswer.contains(sha) {
                result.tappedBeforeAnAnswer.remove(sha)
                if checked == .stays, result.marks[sha] == .send {
                    result.marks[sha] = .stays
                    result.tapped.remove(sha)
                }
                continue
            }
            if !result.tapped.contains(sha) { result.marks[sha] = checked }
        }
        return result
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
