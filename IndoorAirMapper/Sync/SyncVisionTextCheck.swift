import Foundation
import ImageIO
import Vision
import IndoorAirMapperCore

/// The owner, 2026-10-31: private information in pictures, not only people. Apple's Vision, on the
/// iPad, reads the picture as it is, turned a quarter both ways and upside down (task 88: the same four looks as the
/// people check, `PictureLooks`), because a scan picture is the camera's own landscape image. Nothing
/// leaves the iPad. The words go no further than this function: each one is reduced to a count of
/// letters and digits right here (`PictureTextBox`), and only the count of word boxes comes back.
/// Please never store, log, send or export the words.
///
/// When Vision can't read the picture or can't run the request, it throws, and the Check pictures
/// screen marks the picture as staying. The rule itself, and why, is in `PictureTextRule`.
///
/// These settings were fixed before the first measurement: the accurate level; no language
/// correction, which is about guessing better words, not about finding text; any language Vision
/// knows, because this has to work in any building; and no smallest text height (the default skips
/// anything under 1/32 of the picture's height, far larger than what a person can read in a picture).
///
/// Measured 2026-10-31 on the Mac, on the 1,081 pictures in the lab, after the rule was fixed (a test
/// set only): it held back 66, of which 38 were not already held by the people check. No picture had
/// more than 2 word boxes, which fits this limit: on a made-up page, lines at
/// about 1.3% of the picture's height were all found and lines at about 1.1% or less were not, at any
/// setting. So small text a person could still read gets through, and the person's look has to catch it.
struct SyncVisionTextCheck: SyncTextChecking {
    /// Fix round 1 (review M1): Check Pictures looks at `.utility`; the look ahead in the background passes `.background`.
    var priority: TaskPriority = .utility

    func textBoxCount(imageAt url: URL) async throws -> Int {
        try await Task.detached(priority: priority) {
            try Self.look(at: url)
        }.value
    }

    private static func look(at url: URL) throws -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var looks: [[PictureTextBox]] = []
        // Task 88 (code audit H3): the same four looks as the people check, upside down included.
        for orientation in PictureLooks.orientations {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.automaticallyDetectsLanguage = true
            request.minimumTextHeight = 0
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            // A request that ran has results, even if empty. None at all must never count as "no text".
            guard let observations = request.results else { throw CocoaError(.fileReadUnknown) }
            looks.append(observations.compactMap { observation in
                observation.topCandidates(1).first.map { PictureTextBox(confidence: $0.confidence, recognized: $0.string) }
            })
        }
        return PictureTextRule.wordBoxCount(inLooks: looks)
    }
}
