import XCTest

/// The room is in view AND drawn, in portrait and landscape: after opening, after Reset, after
/// turning the iPad while the review is open, and with the suggestion panel open. "In view" comes
/// from the model's own projection (the DEBUG element `review.debug.roomBox`); "drawn" from the
/// screenshot's pixels inside that box, which must mostly differ from the empty background.
@MainActor
final class ReviewRoomInViewUITests: XCTestCase {
    /// `Color(white: 0.93)` behind the RealityView, as relative luminance.
    private static let backgroundLuminance = 0.848
    private static let drawnDifference = 0.05
    /// An empty view has only labels in the box; a drawn room covers most of it.
    private static let minimumDrawnShare = 0.3

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoReview(landscape: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        if landscape {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(QuickWait.untilTurned(app, landscape: true), "turned before the review opens")
        }
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
        return app
    }

    private func capture(_ name: String, _ pixels: ScreenPixels?) {
        guard let directory = ProcessInfo.processInfo.environment["SUGGESTION_SCREENSHOT_DIR"], let png = pixels?.image.pngData() else { return }
        try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }

    /// `checksFill` is off after Suggest a Spot, which frames the suggested spots, not the room.
    private func assertRoomInViewAndDrawn(_ name: String, in app: XCUIApplication, checksFill: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let scene = element("review.scene", in: app)
        let box = element("review.debug.roomBox", in: app)
        XCTAssertTrue(box.waitUntilExists(timeout: 5), "\(name): no room box", file: file, line: line)
        // Audit TEST-11: instead of a fixed second, the room's box (the model's own projection) stands still, so the
        // camera's move (Reset, a turn, the suggestions' framing) has ended.
        XCTAssertTrue(QuickWait.untilSteady(box), "\(name): the room's box kept moving", file: file, line: line)
        let view = scene.frame
        let room = box.frame
        XCTAssertTrue(view.contains(CGPoint(x: room.midX, y: room.midY)), "\(name): the room's middle \(room) is outside the view \(view)", file: file, line: line)
        let fill = Double(((box.value as? String) ?? "").replacingOccurrences(of: "fill=", with: "")) ?? .nan
        if checksFill {
            XCTAssertGreaterThanOrEqual(fill, 0.5, "\(name): the room fills \(fill) of the view", file: file, line: line)
            XCTAssertLessThanOrEqual(fill, 0.95, "\(name): the room fills \(fill) of the view", file: file, line: line)
        }

        // Controls drawn over the model are left out: they are not the room.
        let covers = ["review.place.banner", "review.place.height", "review.viewMode", "review.resetButton"]
            .map { element($0, in: app) }.filter(\.exists).map(\.frame)
        let area = room.intersection(view)
        // Audit TEST-11: the drawing can follow the model's projection by a frame or two, so the share is looked at
        // again (a new screenshot each time) until it is drawn or 5 s have passed, instead of after a fixed second.
        var screenshot = XCUIScreen.main.screenshot()
        var share = 0.0
        _ = QuickWait.until(timeout: 5) {
            screenshot = XCUIScreen.main.screenshot()
            share = drawnShare(of: area, leavingOut: covers, in: ScreenPixels(screenshot))
            return share >= Self.minimumDrawnShare
        }
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        capture(name, ScreenPixels(screenshot))
        XCTAssertGreaterThanOrEqual(share, Self.minimumDrawnShare, "\(name): only \(share) of the room's box is drawn", file: file, line: line)
    }

    /// The share of the points of `area` (every 4 points, the covers left out) that differ from the empty background.
    private func drawnShare(of area: CGRect, leavingOut covers: [CGRect], in pixels: ScreenPixels?) -> Double {
        guard let pixels else { return 0 }
        var drawn = 0
        var counted = 0
        let step: CGFloat = 4
        var y = area.minY
        while y < area.maxY {
            var x = area.minX
            while x < area.maxX {
                if !covers.contains(where: { $0.contains(CGPoint(x: x, y: y)) }) {
                    counted += 1
                    let luminance = pixels.luminance(atX: Int(x * pixels.scale), y: Int(y * pixels.scale))
                    if abs(luminance - Self.backgroundLuminance) > Self.drawnDifference { drawn += 1 }
                }
                x += step
            }
            y += step
        }
        return counted > 0 ? Double(drawn) / Double(counted) : 0
    }

    func testTheRoomIsInViewAndDrawnInPortraitAndAfterTurning() {
        let app = openDemoReview()
        assertRoomInViewAndDrawn("t28-room-portrait-open", in: app)
        element("review.resetButton", in: app).tap()
        assertRoomInViewAndDrawn("t28-room-portrait-reset", in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(QuickWait.untilTurned(app, landscape: true, steady: element("review.scene", in: app)))
        assertRoomInViewAndDrawn("t28-room-turned-to-landscape", in: app)
        element("review.resetButton", in: app).tap()
        assertRoomInViewAndDrawn("t28-room-landscape-reset", in: app)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(QuickWait.untilTurned(app, landscape: false, steady: element("review.scene", in: app)))
        assertRoomInViewAndDrawn("t28-room-turned-back-to-portrait", in: app)
    }

    func testTheRoomIsInViewAndDrawnWhenOpenedInLandscape() {
        let app = openDemoReview(landscape: true)
        assertRoomInViewAndDrawn("t28-room-landscape-open", in: app)
        element("review.resetButton", in: app).tap()
        assertRoomInViewAndDrawn("t28-room-landscape-open-reset", in: app)
    }

    /// The owner's case: suggestions open in portrait, then the iPad is turned.
    func testTheRoomStaysDrawnWithSuggestionsWhenTurned() {
        let app = openDemoReview()
        element("review.add", in: app).tap()
        element("review.add.sampler", in: app).tap()
        app.buttons["AerosolSense"].tap()
        element("review.place.suggest", in: app).tap()
        XCTAssertTrue(element("review.suggestion.row.0", in: app).waitUntilExists(timeout: 20))
        XCTAssertTrue(QuickWait.untilSteady(element("review.suggestion.plate.0", in: app)), "the plates stand still")
        assertRoomInViewAndDrawn("t28-suggestions-portrait", in: app, checksFill: false)
        assertBestPlateIsFilled(in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(QuickWait.untilTurned(app, landscape: true, steady: element("review.scene", in: app)))
        XCTAssertTrue(QuickWait.untilSteady(element("review.suggestion.plate.0", in: app)), "the plates stand still")
        assertRoomInViewAndDrawn("t28-suggestions-landscape", in: app, checksFill: false)
        assertBestPlateIsFilled(in: app)
    }

    /// The "Best spot" plate is filled (dark purple behind white text), the others are outlined
    /// on a light background: measured from the pixels, in the middle band of each plate.
    private func assertBestPlateIsFilled(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        guard let pixels = ScreenPixels(XCUIScreen.main.screenshot()) else { return XCTFail("no pixels", file: file, line: line) }
        func median(_ index: Int) -> Double? {
            let plate = element("review.suggestion.plate.\(index)", in: app)
            guard plate.exists else { return nil }
            let values = pixels.luminances(in: plate.frame.insetBy(dx: 3, dy: 3)).sorted()
            return values.isEmpty ? nil : values[values.count / 2]
        }
        guard let best = median(0) else { return XCTFail("no best plate", file: file, line: line) }
        XCTAssertLessThan(best, 0.35, "The best plate is filled with a dark color", file: file, line: line)
        for index in 1..<3 {
            guard let other = median(index) else { continue }
            XCTAssertGreaterThan(other, 0.5, "Plate \(index) is outlined on a light background", file: file, line: line)
        }
    }
}
