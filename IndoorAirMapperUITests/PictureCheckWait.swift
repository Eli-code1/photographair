import Foundation

/// How long a test waits for `pictureReview.tally` after opening Check pictures.
enum PictureCheckWait {
    /// The simulator reads text with its processor, three turns per picture, and the time depends on how busy the Mac is; a passing wait returns as soon as the tally shows.
    static let tally: TimeInterval = 180
}
