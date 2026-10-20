import XCTest

/// Task 35: details are one tap away behind a `DetailsToggle`, whose accessibility value is
/// "open" or "closed". Tests that read a detail open it first, and only when it is closed.
extension XCUIApplication {
    @MainActor
    func openDetails(_ identifier: String, scrolling container: XCUIElement? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = descendants(matching: .any).matching(identifier: identifier).firstMatch
        if let container {
            scrollGently(to: toggle, in: container)
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "\(identifier) is on the first view", file: file, line: line)
        if (toggle.value as? String) != "open" { toggle.tap() }
    }

    /// Task 85: one slow swipe over `container`, so the list stops where the finger stops. A plain
    /// swipe flicked an iPhone's short list straight to its end, and the row looked for was gone
    /// from the tree again (a press and drag did not scroll a list at all).
    @MainActor
    func scrollGently(_ container: XCUIElement, up: Bool = true) {
        if up { container.swipeUp(velocity: .slow) } else { container.swipeDown(velocity: .slow) }
    }

    /// Scrolls `container` gently until `target` is in the tree: up first, then back down. A row
    /// on the edge of the list gets one or two swipes more, until it is wholly inside the list.
    /// Nothing moves when the target is already there. (A text inside a combined row is never
    /// "hittable" for XCUITest, so that is not the test.)
    @MainActor
    func scrollGently(to target: XCUIElement, in container: XCUIElement, steps: Int = 8) {
        for up in [true, false] {
            for _ in 0..<steps where !target.exists { scrollGently(container, up: up) }
            if target.exists {
                for _ in 0..<2 where target.exists && !container.frame.insetBy(dx: 0, dy: 8).contains(target.frame) {
                    scrollGently(container, up: up)
                }
                return
            }
        }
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
