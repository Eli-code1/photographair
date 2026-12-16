#if DEBUG
import Foundation

extension RGBCaptureFile {
    /// Which saved picture each point belongs to: the newest kept picture taken no later than when it was seen.
    /// `ids`: the kept pictures' numbers, oldest first; `pointIds`: the picture number when each point was seen.
    /// A point seen before the first kept picture gets -1 (no picture), as `pointFrameIndex` says.
    static func pointTags(_ ids: [Int], _ pointIds: [Int]) -> [Int] {
        pointIds.map { t in
            var lo = 0, hi = ids.count
            while lo < hi { let mid = (lo + hi) / 2; if ids[mid] <= t { lo = mid + 1 } else { hi = mid } }
            return lo - 1
        }
    }
}
#endif
