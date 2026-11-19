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
        XCTAssertTrue(toggle.waitUntilExists(timeout: 5), "\(identifier) is on the first view", file: file, line: line)
        if (toggle.value as? String) != "open" { toggle.tap() }
    }

    /// Task b110: a row of Diagnostics' Developer section (the launch passes `-uiTestingShowsDeveloper`), which sits at
    /// the bottom of the list, scrolled to. Any other row of Diagnostics too: on an iPhone the list is longer than the
    /// screen, and a row below the fold is not in the tree until it is scrolled to.
    @MainActor
    func developerRow(_ identifier: String) -> XCUIElement {
        let list = descendants(matching: .any).matching(identifier: "diagnostics.list").firstMatch
        _ = list.waitForExistence(timeout: 5)
        let row = descendants(matching: .any).matching(identifier: identifier).firstMatch
        scrollGently(to: row, in: list, steps: 12)
        return row
    }

    /// Task b110: Settings' last row, Diagnostics, scrolled to and tapped (on an iPhone it is below the fold).
    @MainActor
    func openDiagnosticsFromSettings(file: StaticString = #filePath, line: UInt = #line) {
        _ = navigationBars["Settings"].waitForExistence(timeout: 5)
        let link = descendants(matching: .any).matching(identifier: "settings.diagnosticsLink").firstMatch
        scrollGently(to: link, in: self, steps: 12)
        XCTAssertTrue(link.waitForExistence(timeout: 5), "the Diagnostics row", file: file, line: line)
        link.tap()
        _ = descendants(matching: .any).matching(identifier: "diagnostics.list").firstMatch.waitForExistence(timeout: 5)
    }

    /// Task 85: one swipe over `container` at a middling speed, so the list stops near where the
    /// finger stops. A flick (the default) sent an iPhone's short list straight to its end, and
    /// the row looked for was gone from the tree again; a slow swipe did not move the list at all.
    @MainActor
    func scrollGently(_ container: XCUIElement, up: Bool = true) {
        let velocity = XCUIGestureVelocity(300)
        if up { container.swipeUp(velocity: velocity) } else { container.swipeDown(velocity: velocity) }
    }

    /// Scrolls `container` gently until `target` is in the tree: up first, then back down. A row
    /// on the edge of the list gets a swipe more towards the inside, at most two. Nothing moves
    /// when the target is already there. (A text inside a combined row is never "hittable" for
    /// XCUITest, so that is not the test.)
    @MainActor
    func scrollGently(to target: XCUIElement, in container: XCUIElement, steps: Int = 8) {
        for up in [true, false] {
            for _ in 0..<steps {
                guard !target.exists else { break }
                scrollGently(container, up: up)
            }
            if target.exists { break }
        }
        for _ in 0..<2 {
            guard target.exists else { break }
            let inside = container.frame.insetBy(dx: 0, dy: 8)
            if target.frame.minY < inside.minY {
                scrollGently(container, up: false)
            } else if target.frame.maxY > inside.maxY {
                scrollGently(container, up: true)
            } else {
                break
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
