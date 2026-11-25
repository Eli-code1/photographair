import Foundation

/// Build 75: the Check pictures screen shows a room's pictures in labeled groups, so a vent's crop,
/// a scan picture of it and a photo of it read as what they are: different files.
public struct PictureReviewGroup: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case vent, photo, scan

        public var title: String {
            switch self {
            case .vent: return "Vent pictures"
            case .photo: return "Your pictures"
            case .scan: return "Scan pictures"
            }
        }
    }

    public var id: String { kind.rawValue }
    public let kind: Kind
    public let pictures: [ReviewPicture]
}

extension PictureReview {
    /// What the Check pictures screen shows, and what its card counts: the same bytes are one tile.
    public static func tiles(of pictures: [ReviewPicture]) -> [ReviewPicture] {
        groups(of: pictures).flatMap(\.pictures)
    }

    /// The groups that have pictures, in a fixed order, each file once.
    public static func groups(of pictures: [ReviewPicture]) -> [PictureReviewGroup] {
        // A file is in one folder, so one path can't be listed twice. The same bytes can be: every
        // answer about a candidate keeps its own copy of the candidate's picture. The mark goes by
        // the bytes, so one tile decides for all the copies.
        var seen = Set<String>()
        return PictureReviewGroup.Kind.allCases.compactMap { kind in
            let unique = pictures.filter { $0.groupKind == kind && seen.insert($0.sha256).inserted }
            return unique.isEmpty ? nil : PictureReviewGroup(kind: kind, pictures: unique)
        }
    }
}

extension ReviewPicture {
    /// A vent's crop shows whole, so nothing of it is cut off. The others fill their cell.
    public var fillsItsTile: Bool { kind != .answeredPicture }

    var groupKind: PictureReviewGroup.Kind? {
        switch kind {
        // Task b119: a picture the person answered Not a Vent is no vent picture; it shows with the scan pictures.
        case .answeredPicture: return isAnsweredNotAVent ? .scan : .vent
        case .photo: return .photo
        case .scanPicture: return .scan
        case .roomFile, .answeredPictureSidecar, .scanPictureSidecar, .worldMap, .model, .projectFile, .sensor, .sensorLog, .log, .consent, .ontology: return nil
        }
    }
}

extension ReviewPicture {
    /// Task b119: the sidecar next to an answered picture says the person answered Not a Vent. Read
    /// once per file and its bytes (review finding 8): the grid asks on every redraw.
    var isAnsweredNotAVent: Bool {
        guard kind == .answeredPicture else { return false }
        return AnsweredOutcomeCache.shared.isNotAVent(self)
    }
}

/// Task b119: what each answered picture's sidecar says, by the picture's path and bytes.
final class AnsweredOutcomeCache: @unchecked Sendable {
    static let shared = AnsweredOutcomeCache()
    private let lock = NSLock()
    private var known: [String: Bool] = [:]

    func isNotAVent(_ picture: ReviewPicture) -> Bool {
        let key = picture.relativePath + "#" + picture.sha256
        lock.lock()
        if let value = known[key] { lock.unlock(); return value }
        lock.unlock()
        let sidecar = picture.url.deletingPathExtension().appendingPathExtension("json")
        var value = false
        if let data = try? Data(contentsOf: sidecar), let answer = try? JSONDecoder().decode(Outcome.self, from: data) {
            value = answer.outcome == HVACAnswerOutcome.rejected.rawValue
        }
        lock.lock()
        known[key] = value
        lock.unlock()
        return value
    }

    private struct Outcome: Decodable {
        let outcome: String
    }
}
