#if DEBUG
import Foundation
import IndoorAirMapperCore
import UIKit

/// `-seedPictureReview` (debug builds only): the in-memory store of the UI tests has no folders, so
/// the room's Check pictures card and screen get a made-up room folder in the temporary folder: two
/// plain pictures and one of a drawn sign. The people check stands aside (the simulator refuses its
/// requests, so every picture would stay), which leaves the text check to decide the marks.
enum PictureReviewSeeder {
    static let launchArgument = "-seedPictureReview"

    struct NoPeople: SyncPeopleChecking {
        func showsPeople(imageAt url: URL) async throws -> Bool { false }
    }

    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }

    static let directory: URL? = {
        guard isRequested else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picture-review-\(UUID().uuidString)", isDirectory: true)
        let photos = folder.appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
            for (name, color, sign) in [("wall", UIColor.systemGray4, nil), ("sign", UIColor.white, "ROOM SAMPLE SIGN"), ("floor", UIColor.brown, nil)] as [(String, UIColor, String?)] {
                try picture(color: color, sign: sign)?.write(to: photos.appendingPathComponent(name + ".jpg"))
            }
        } catch {
            return nil
        }
        return folder
    }()

    private static func picture(color: UIColor, sign: String?) -> Data? {
        let size = CGSize(width: 960, height: 720)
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
