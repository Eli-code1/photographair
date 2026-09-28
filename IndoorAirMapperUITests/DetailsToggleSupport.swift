import XCTest

/// Task 35: details are one tap away behind a `DetailsToggle`, whose accessibility value is
/// "open" or "closed". Tests that read a detail open it first, and only when it is closed.
extension XCUIApplication {
    @MainActor
    func openDetails(_ identifier: String, scrolling container: XCUIElement? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = descendants(matching: .any).matching(identifier: identifier).firstMatch
        if let container {
            for _ in 0..<6 where !(toggle.exists && toggle.isHittable) { container.swipeUp() }
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "\(identifier) is on the first view", file: file, line: line)
        if (toggle.value as? String) != "open" { toggle.tap() }
    }

    /// Scrolls `container` until `target` is clear of the "Use This Spot" bar pinned under the
    /// suggestion list: a row under the bar counts as hittable for XCUITest, but a tap lands on the bar.
    @MainActor
    func scrollAboveUseBar(_ target: XCUIElement, in container: XCUIElement) {
        let bar = descendants(matching: .any).matching(identifier: "review.suggestion.use").firstMatch
        for _ in 0..<6 {
            let limit = bar.exists ? bar.frame.minY - 16 : container.frame.maxY
            if target.exists, target.isHittable, target.frame.maxY < limit { return }
            container.swipeUp()
        }
    }
}
