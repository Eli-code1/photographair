import XCTest

/// Waits that look at once.
///
/// Apple's `waitForExistence(timeout:)` and `waitForNonExistence(timeout:)` make their first look
/// only after a second, so every wait cost a second even when the element was already on screen.
/// The suite of build 80 waited about 1,600 times, and nearly every wait found its element on the
/// first look: close to half an hour of the 158 minutes. These look at once, then again every fifth
/// of a second until the element is there (or gone) or the time is up, and return what Apple's
/// waits return. Each look reads the screen afresh, as Apple's does.
extension XCUIElement {
    /// True as soon as the element exists, false if it still doesn't after `timeout` seconds.
    func waitUntilExists(timeout: TimeInterval) -> Bool {
        QuickWait.until(timeout: timeout) { self.exists }
    }

    /// True as soon as the element is gone, false if it is still there after `timeout` seconds.
    func waitUntilGone(timeout: TimeInterval) -> Bool {
        QuickWait.until(timeout: timeout) { !self.exists }
    }

    /// "It closed", after a tap that closes this element (a sheet, an inspector, a banner): first it may take
    /// up to `within` seconds to go, since it can still be sliding away when the tap returns, then it must stay
    /// gone for `staysGoneFor` seconds. Apple's old wait made its first look about a second after the tap; a
    /// quick look at the moment of the tap failed an element that was still closing (build 83's full run,
    /// ReviewUITests, the inspector after a delete). Each failure names `check`.
    func assertCloses(_ check: String, within: TimeInterval = 5, staysGoneFor: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitUntilGone(timeout: within), "\(check): still there \(Int(within)) s after the tap", file: file, line: line)
        XCTAssertFalse(waitUntilExists(timeout: staysGoneFor), "\(check): it came back", file: file, line: line)
    }
}

enum QuickWait {
    /// The pause between two looks. A look itself takes 0.2 to 0.7 s on these screens.
    static let pause: TimeInterval = 0.2

    /// How much longer every wait may take on a slow Mac. GitHub's free Macs (3 cores, no graphics chip) draw
    /// Review in 3D a few times slower than the Studio, and in the trial of 2026-12-13 a different pair of tests
    /// ran out of time in each run. The checks there set `TEST_RUNNER_UITEST_WAIT_SCALE` (xcodebuild hands it to the
    /// tests as `UITEST_WAIT_SCALE`); anywhere else it is 1, so a wait that finds its element at once is as quick as
    /// ever and only a wait that would have failed takes longer.
    static let slowMacScale: Double = {
        guard let text = ProcessInfo.processInfo.environment["UITEST_WAIT_SCALE"], let scale = Double(text) else { return 1 }
        return min(max(scale, 1), 10)
    }()

    /// Looks at once, then after every pause, until `condition` holds or `timeout` (times `slowMacScale`) has
    /// passed; the last look is made at the deadline, so a condition met just in time still counts.
    @MainActor
    static func until(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout * slowMacScale)
        while true {
            if condition() { return true }
            let now = Date()
            if now >= deadline { return false }
            RunLoop.current.run(until: min(deadline, now.addingTimeInterval(pause)))
        }
    }

    /// Waits until one of `elements` exists and gives the index of the first one that does, or nil
    /// when none came within `timeout`. For a screen that can be one of two, without spending a
    /// whole timeout on the one that isn't there.
    @MainActor
    static func firstOf(_ elements: [XCUIElement], timeout: TimeInterval) -> Int? {
        var found: Int?
        _ = until(timeout: timeout) {
            found = elements.firstIndex { $0.exists }
            return found != nil
        }
        return found
    }

    /// The same for a predicate on an element or a query (what `XCTNSPredicateExpectation` did).
    /// A predicate on an element's label or state is looked at only once the element exists:
    /// reading the label of an element that isn't there yet fails the test, and Apple's wait gave it
    /// a second to come before its first look.
    @MainActor
    static func until(_ predicate: NSPredicate, on object: Any, timeout: TimeInterval) -> Bool {
        let needsTheElement = !predicate.predicateFormat.contains("exists")
        return until(timeout: timeout) {
            if needsTheElement, let element = object as? XCUIElement, !element.exists { return false }
            return predicate.evaluate(with: object)
        }
    }
}

/// Audit TEST-11: waits that replace fixed sleeps after turning the iPad or moving the 3D view.
extension QuickWait {
    /// The element's frame is the same on two looks in a row, so an animation that moves it has ended.
    @MainActor
    static func untilSteady(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        var last: CGRect?
        return until(timeout: timeout) {
            guard element.exists else {
                last = nil
                return false
            }
            let frame = element.frame
            defer { last = frame }
            return frame == last
        }
    }

    /// After `XCUIDevice.shared.orientation` was set: the app's window has the new shape, and `steady` (the window when
    /// none is given) stands still.
    @MainActor
    static func untilTurned(_ app: XCUIApplication, landscape: Bool, steady: XCUIElement? = nil, timeout: TimeInterval = 10) -> Bool {
        let window = app.windows.firstMatch
        let turned = until(timeout: timeout) {
            let frame = window.frame
            return landscape ? frame.width > frame.height : frame.height > frame.width
        }
        return turned && untilSteady(steady ?? window, timeout: timeout)
    }
}
