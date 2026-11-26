import Foundation

/// Task 88. The owner, on build 96 from TestFlight: "before you click review pictures the tool should be READY!" After a
/// fresh install the people model took 90 seconds to load, and Review Pictures opened before its checks were done.
///
/// So every place that opens Review Pictures (the room's card, the project screen's line, the rooms in Share Pictures for
/// Research) waits while its pictures are being checked, with one small quiet line ("Checking 12 pictures") and its
/// button not yet usable, and opens at once when every picture has its answer. Nothing here lets a picture go: a person
/// still looks at each one and taps Done (the university approval rests on this).
public enum PictureCheckReadiness {
    /// The pictures of one room that Review Pictures would show.
    public struct Count: Equatable, Sendable {
        /// Pictures nobody has decided about (the same bytes count once, as on the screen).
        public var waiting: Int
        /// Of those, the ones still without an answer that a check can still get to.
        public var unchecked: Int
        /// Of those, the ones without an answer that no check could read this launch (task 107: marked to upload, like
        /// every picture no check flagged).
        public var couldNotCheck: Int

        public init(waiting: Int, unchecked: Int, couldNotCheck: Int) {
            self.waiting = waiting
            self.unchecked = unchecked
            self.couldNotCheck = couldNotCheck
        }
    }

    public enum State: Equatable, Sendable {
        /// Every picture has its answer: the entry opens Review Pictures with every mark on.
        case ready
        /// The iPad is checking (task 102: the entry opens all the same).
        case checking(pictures: Int)
        /// The iPad couldn't check these (task 102: the iPad gave up on the people model for this launch, or the pictures
        /// couldn't be read; never because a check is still waiting). Task 107: the screen marks them to upload, so the
        /// line asks the person to look at them closely.
        case couldNotCheck(pictures: Int)

        /// The entry can be used. Task 102 (Eli, build 97: "It should check, not do a timeout until it's open, and then if
        /// it doesn't load in 5 seconds then timeout and fail"): also while the pictures are being checked. Opening
        /// Review Pictures gives the checks 5 more seconds (`PictureReviewText.automaticCheckLimit`); what has no answer
        /// then shows as not checked (task 107: marked to upload unless tapped), and the checks go on.
        public var opens: Bool {
            switch self {
            case .ready, .couldNotCheck, .checking: return true
            }
        }

        /// The line beside the entry, nil for none.
        public var line: String? {
            switch self {
            case .ready: return nil
            case .checking(let pictures): return PictureCheckReadiness.checkingLine(pictures: pictures)
            case .couldNotCheck(let pictures): return PictureCheckReadiness.couldNotCheckLine(pictures: pictures)
            }
        }

        /// The line's kind (`AppMessage.picturesBeingChecked`, `.picturesNotChecked`).
        public var kind: MessageKind? {
            switch self {
            case .ready: return nil
            case .checking: return AppMessage.picturesBeingChecked.kind
            case .couldNotCheck: return AppMessage.picturesNotChecked.kind
            }
        }
    }

    /// `checkRuns`: a pass of the look ahead runs, or the people model loads. When none runs, nothing would ever finish
    /// the count, so the entry shows nothing and the screen looks at what is left, as it always has. Task 102:
    /// `modelUnavailable` is only a model the iPad gave up on (`PicturePrecheckRule.peopleModelGaveUp`).
    public static func state(_ count: Count, checkRuns: Bool, modelUnavailable: Bool) -> State {
        let withoutAnAnswer = count.unchecked + count.couldNotCheck
        guard withoutAnAnswer > 0 else { return .ready }
        if modelUnavailable { return .couldNotCheck(pictures: withoutAnAnswer) }
        if count.unchecked > 0, checkRuns { return .checking(pictures: count.unchecked) }
        if count.couldNotCheck > 0 { return .couldNotCheck(pictures: count.couldNotCheck) }
        return .ready
    }

    /// "Checking 12 pictures", beside a small spinner.
    public static func checkingLine(pictures: Int) -> String {
        "Checking \(pictures) \(pictures == 1 ? "picture" : "pictures")"
    }

    /// "The iPad couldn't check 3 pictures, so look at them closely before you tap Done." Task 107: they're marked to
    /// upload like every picture no check flagged, so the line says what to do, not that they stay.
    public static func couldNotCheckLine(pictures: Int) -> String {
        pictures == 1
            ? "The iPad couldn't check 1 picture, so look at it closely before you tap Done."
            : "The iPad couldn't check \(pictures) pictures, so look at them closely before you tap Done."
    }

    static var checkingTexts: [String] { [checkingLine(pictures: 1), checkingLine(pictures: 12)] }
    static var couldNotCheckTexts: [String] { [couldNotCheckLine(pictures: 1), couldNotCheckLine(pictures: 3)] }
    public static var allTexts: [String] { checkingTexts + couldNotCheckTexts }
}

extension PictureReview {
    /// Task 88: the mark of a picture that reaches the grid without an answer of the checks (none could read it, or it
    /// came in just then). Task 107, the owner's decision of 2026-11-25: marked to upload, the same as `defaultMark` for a
    /// picture no check flagged; the person keeps it on this iPad with a tap. (Tasks 88 to 102 kept it on the iPad.)
    public static let markWithoutAnAnswer = PictureDecision.send

    /// Task 88: how many pictures of the room wait and how many of them still have no answer of the checks. Cheap, as
    /// `waitingCount`: only the picture folders are listed, and a picture is hashed only when it is new or changed.
    /// `couldNotCheck`: the pictures no check could read this launch (`PicturePrecheck`).
    public static func readinessCount(inRoomDirectory directory: URL, hashes: PictureHashCache = PictureHashCache(),
                                      couldNotCheck: Set<String> = []) -> PictureCheckReadiness.Count {
        let book = SyncPeopleBook.load(fromDirectory: directory)
        var waiting: Set<String> = []
        var unchecked: Set<String> = []
        var failed: Set<String> = []
        for file in pictureFiles(inRoomDirectory: directory) {
            guard let sha = hashes.hash(of: file.url), book.decisions[sha] == nil else { continue }
            waiting.insert(sha)
            guard !PicturePrecheckRule.hasItsAnswer(sha256: sha, book: book) else { continue }
            if couldNotCheck.contains(sha) { failed.insert(sha) } else { unchecked.insert(sha) }
        }
        return PictureCheckReadiness.Count(waiting: waiting.count, unchecked: unchecked.count, couldNotCheck: failed.count)
    }
}
