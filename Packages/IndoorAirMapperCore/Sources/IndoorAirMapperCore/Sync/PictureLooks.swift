import Foundation
import ImageIO

/// Task 88 (code audit H3, SYNC-3): the looks both checks of Review Pictures make at a picture. A scan picture is the
/// camera's own landscape image: held in portrait it lies on one side or the other, held landscape the other way round it
/// is upside down. The people check got its fourth look on 2026-11-24; the text check kept three, so a page or a badge in
/// an upside down picture was read only upside down and sideways. Now one list for both.
public enum PictureLooks {
    /// In clockwise quarter turns: as it is, a quarter both ways, then upside down.
    public static let quarterTurns = [0, 1, 3, 2]

    /// The same looks for Vision (the text check): the orientation that turns the stored picture by that many clockwise
    /// quarter turns, as `RFDETRVentModel.fillInput` does for the people check.
    public static func orientation(quarterTurns turns: Int) -> CGImagePropertyOrientation {
        switch ((turns % 4) + 4) % 4 {
        case 1: return .right
        case 2: return .down
        case 3: return .left
        default: return .up
        }
    }

    public static var orientations: [CGImagePropertyOrientation] { quarterTurns.map(orientation(quarterTurns:)) }
}
