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

    /// Task 85: one slow drag over half of `container`, with no flick. On an iPhone a flick sent a
    /// short list straight to its end, and the row looked for was gone from the tree again.
    @MainActor
    func scrollGently(_ container: XCUIElement, up: Bool = true, atX x: CGFloat = 0.5) {
        let from = container.coordinate(withNormalizedOffset: CGVector(dx: x, dy: up ? 0.75 : 0.25))
        let to = container.coordinate(withNormalizedOffset: CGVector(dx: x, dy: up ? 0.25 : 0.75))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.3)
    }

    /// Scrolls `container` gently until `target` is in the tree and can be tapped: up first, then
    /// back down. Nothing moves when the target is already there.
    @MainActor
    func scrollGently(to target: XCUIElement, in container: XCUIElement, atX x: CGFloat = 0.5, steps: Int = 8) {
        for up in [true, false] {
            for _ in 0..<steps where !(target.exists && target.isHittable) { scrollGently(container, up: up, atX: x) }
            if target.exists && target.isHittable { return }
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
