#if DEBUG
import Foundation
import IndoorAirMapperCore
import UIKit

/// `-seedPictureReview` (debug builds only): the in-memory store of the UI tests has no folders, so
/// the room's Check pictures card and screen get a made-up room folder in the temporary folder: two
/// plain pictures and one of a drawn sign. The people check stands aside (the simulator refuses its
/// requests), and a repeatable text result keeps the grid tests independent of Vision startup time.
enum PictureReviewSeeder {
    static let launchArgument = "-seedPictureReview"

    struct NoPeople: SyncPeopleChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool { false }
    }

    struct TextCheck: SyncTextChecking {
        func textBoxCount(imageAt url: URL) async throws -> Int {
            url.lastPathComponent == "sign.jpg" ? 1 : 0
        }
    }

    struct SlowWallCheck: SyncPeopleChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool {
            if url.lastPathComponent == "wall.jpg" { try await Task.sleep(for: .seconds(30)) }
            return false
        }
    }

    /// Task 88: the check of wall.jpg never ends while the test looks (`-seedPictureReviewStuckCheck`), so a busy
    /// simulator can't finish it before the grid shows.
    struct StuckWallCheck: SyncPeopleChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool {
            if url.lastPathComponent == "wall.jpg" { try await Task.sleep(for: .seconds(3_600)) }
            return false
        }
    }

    static var peopleCheck: any SyncPeopleChecking {
        if ProcessInfo.processInfo.arguments.contains("-seedPictureReviewStuckCheck") {
            return StuckWallCheck()
        }
        if ProcessInfo.processInfo.arguments.contains("-seedPictureReviewSlowCheck") {
            return SlowWallCheck()
        }
        return NoPeople()
    }

    /// Added to the seed: a tall vent crop and a scan picture, each with its sidecar, for the groups.
    static let groupsArgument = "-seedPictureReviewGroups"

    /// Task 88: Review Pictures opens before its checks finish (the places that open it don't wait).
    static let opensAtOnceArgument = "-seedPictureReviewOpensAtOnce"

    /// Added to the seed: a second file with the same bytes as the wall photo.
    static let copiesArgument = "-seedPictureReviewCopies"

    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }

    static let directory: URL? = {
        guard isRequested else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picture-review-\(UUID().uuidString)", isDirectory: true)
        let photos = folder.appendingPathComponent("photos", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
            for (name, color, sign) in [("wall", UIColor.systemGray4, nil), ("sign", UIColor.white, "ROOM SAMPLE SIGN"), ("floor", UIColor.brown, nil)] as [(String, UIColor, String?)] {
                try picture(color: color, sign: sign)?.write(to: photos.appendingPathComponent(name + ".jpg"))
            }
            if ProcessInfo.processInfo.arguments.contains(copiesArgument) {
                try FileManager.default.copyItem(at: photos.appendingPathComponent("wall.jpg"), to: photos.appendingPathComponent("wall-copy.jpg"))
            }
            if ProcessInfo.processInfo.arguments.contains(groupsArgument) {
                try seedGroups(in: folder)
            }
        } catch {
            return nil
        }
        return folder
    }()

    private static func seedGroups(in folder: URL) throws {
        let vents = folder.appendingPathComponent(HVACAnsweredPictures.folderName, isDirectory: true)
        let frames = folder.appendingPathComponent(DatasetFrames.folderName, isDirectory: true)
        for directory in [vents, frames] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try picture(color: .systemTeal, sign: nil, size: CGSize(width: 200, height: 600))?.write(to: vents.appendingPathComponent("vent.jpg"))
        try Data("{}".utf8).write(to: vents.appendingPathComponent("vent.json"))
        try picture(color: .systemIndigo, sign: nil)?.write(to: frames.appendingPathComponent("frame-0001.jpg"))
        try Data("{}".utf8).write(to: frames.appendingPathComponent("frame-0001.json"))
    }

    private static func picture(color: UIColor, sign: String?, size: CGSize = CGSize(width: 960, height: 720)) -> Data? {
        return UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.9) { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            guard let sign else { return }
            let words = NSAttributedString(string: sign, attributes: [.font: UIFont.boldSystemFont(ofSize: 72), .foregroundColor: UIColor.black])
            words.draw(at: CGPoint(x: 80, y: 320))
        }
    }
}
#endif
