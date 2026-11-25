import XCTest

/// A paced walk for the owner's demo video (2026-11-10): open a room, check its pictures, keep one on the
/// iPad, and finish. It runs only when DEMO_VIDEO_MARKS is set (TEST_RUNNER_ in front of it on the command
/// line), and writes the time of each step there so the video's captions line up. The pictures are the
/// made-up ones of `-seedPictureReview`, and the store is a temporary one with no key, so nothing is sent anywhere.
@MainActor
final class DemoVideoUITests: XCTestCase {
    private var marks: [[String: Any]] = []

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func mark(_ step: String) {
        marks.append(["step": step, "time": Date().timeIntervalSince1970])
    }

    private func pause(_ seconds: Double) {
        Thread.sleep(forTimeInterval: seconds)
    }

    func testCheckARoomsPicturesBeforeItIsSent() throws {
        guard let path = ProcessInfo.processInfo.environment["DEMO_VIDEO_MARKS"] else {
            throw XCTSkip("The demo walk runs only for the demo video (DEMO_VIDEO_MARKS).")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedPictureReview", "-seedPictureReviewGroups"]
        app.launch()

        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 15))
        mark("projects")
        pause(3)
        card.tap()

        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        mark("project")
        pause(2.5)
        room.tap()

        let waiting = element("room.picturesWaiting", in: app)
        XCTAssertTrue(waiting.waitUntilExists(timeout: 10))
        mark("card")
        pause(4.5)
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(PictureCheckWait.untilReady(check))
        check.tap()

        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: PictureCheckWait.tally))
        mark("screen")
        pause(6)

        // The person sees something the iPad missed and keeps that picture here.
        mark("tap")
        pause(1.5)
        app.buttons.matching(NSPredicate(format: "identifier == 'pictureReview.tile' AND label == 'Allowed to share'")).firstMatch.tap()
        pause(4)

        mark("done")
        pause(1.5)
        element("pictureReview.done", in: app).tap()
        XCTAssertTrue(waiting.waitUntilGone(timeout: 10))
        mark("after")
        pause(6)
        mark("end")

        let data = try JSONSerialization.data(withJSONObject: marks, options: [.prettyPrinted])
        try data.write(to: URL(fileURLWithPath: path))
    }
}
