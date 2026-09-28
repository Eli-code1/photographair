import Foundation

enum PlacementNumberFormat {
    /// Numbers in placement text always use "." whatever the device locale. Created once: making a Locale for each of
    /// the thousands of numbers formatted per room is slow.
    static let posix = Locale(identifier: "en_US_POSIX")
}
