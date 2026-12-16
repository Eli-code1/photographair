import XCTest

/// Task b112: flipping a SwiftUI switch in a list row. The switch's element covers the whole row, and a tap in the
/// middle of a row doesn't flip it, so the tap goes onto the switch at the row's trailing edge. Until build 89 that tap
/// was 5 percent of the row in from its edge. On iOS 27.2 the switch sits further in (63 points wide, about 18 points
/// from the edge of the row), and in the side panel's 323 point row that tap landed just past it: nothing flipped
/// (the build 89 gate). The tap now goes 50 points in from the trailing edge, inside the switch on iOS 26.5 and 27.2,
/// and the switch must then say it flipped.
extension XCUIElement {
    @MainActor
    func flipSwitch(file: StaticString = #filePath, line: UInt = #line) {
        let before = switchValue
        // On a slow Mac the panel can still be sliding in when the switch first exists, and a tap at where it was
        // lands beside it (GitHub's free Macs, 2026-12-13). So wait until it stands still, tap, and tap once more
        // if it didn't flip.
        _ = QuickWait.untilSteady(self)
        for _ in 0..<2 {
            let inset = min(50, frame.width / 2)
            coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: frame.width - inset, dy: 0)).tap()
            if QuickWait.until(timeout: 3, { self.switchValue != before }) { return }
        }
        XCTFail("the switch flipped (still \(before))", file: file, line: line)
    }

    /// "0" or "1": the switch's value, whatever type the system reports it as.
    var switchValue: String {
        value.map { "\($0)" } ?? ""
    }
}
