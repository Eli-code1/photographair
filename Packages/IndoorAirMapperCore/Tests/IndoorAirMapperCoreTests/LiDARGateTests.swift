import XCTest
@testable import IndoorAirMapperCore

final class LiDARGateTests: XCTestCase {
    func testTheSimulatorAlwaysShowsTheProjectsScreen() {
        XCTAssertEqual(LiDARGate.firstScreen(hasLiDAR: false, isSimulator: true, forcedNoLiDAR: false), .projects)
        XCTAssertEqual(LiDARGate.firstScreen(hasLiDAR: true, isSimulator: true, forcedNoLiDAR: false), .projects)
    }

    func testARealDeviceWithoutLiDARShowsTheNeedsLiDARScreen() {
        XCTAssertEqual(LiDARGate.firstScreen(hasLiDAR: false, isSimulator: false, forcedNoLiDAR: false), .needsLiDAR)
    }

    func testARealDeviceWithLiDARShowsTheProjectsScreen() {
        XCTAssertEqual(LiDARGate.firstScreen(hasLiDAR: true, isSimulator: false, forcedNoLiDAR: false), .projects)
    }

    func testTheTestingSwitchForcesTheScreenEvenInTheSimulator() {
        XCTAssertEqual(LiDARGate.firstScreen(hasLiDAR: false, isSimulator: true, forcedNoLiDAR: true), .needsLiDAR)
        XCTAssertEqual(LiDARGate.firstScreen(hasLiDAR: true, isSimulator: false, forcedNoLiDAR: true), .needsLiDAR)
    }

    func testTheTextsAreCalmAndPlain() {
        XCTAssertEqual(AppMessage.deviceNeedsLiDAR.kind, .information)
        XCTAssertEqual(AppMessage.deviceNeedsLiDAR.place, .firstScreen)
        XCTAssertEqual(AppMessage.deviceNeedsLiDAR.texts, [LiDARGate.title, LiDARGate.line])
        for text in AppMessage.deviceNeedsLiDAR.texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            for word in ["tracking", "frame", "coordinate", "relocalize", "features", "please"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)")
            }
        }
        XCTAssertEqual(LiDARGate.title, "PhotographAir Needs LiDAR")
    }

    /// Task b100 (N6): "iPhone Pro" isn't a product, so the line says "an iPhone Pro model".
    func testTheLineNamesNoProductThatDoesNotExist() {
        XCTAssertEqual(LiDARGate.line, "Scanning rooms needs the LiDAR scanner on an iPad Pro or an iPhone Pro model. This device doesn't have one.")
        XCTAssertFalse(LiDARGate.line.contains("or iPhone Pro."))
    }

    /// Task b100: a device without LiDAR still has something to tap, a way to see the app's screens.
    func testTheDemoButtonIsATitleCaseInformationLabel() {
        XCTAssertEqual(LiDARGate.demoButton, "Look at the Demo Room")
        XCTAssertEqual(AppMessage.deviceNeedsLiDARDemo.kind, .information)
        XCTAssertEqual(AppMessage.deviceNeedsLiDARDemo.place, .firstScreen)
        XCTAssertEqual(AppMessage.deviceNeedsLiDARDemo.texts, [LiDARGate.demoButton])
    }

    /// The button used to do nothing visible when the demo couldn't be opened (the error went only to the log).
    func testADemoThatDidNotOpenSaysSoCalmly() {
        XCTAssertEqual(LiDARGate.demoNotOpened, "Tap Look at the Demo Room again: the demo room didn't open.")
        XCTAssertEqual(AppMessage.deviceNeedsLiDARDemoNotOpened.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.deviceNeedsLiDARDemoNotOpened.place, .firstScreen)
        XCTAssertEqual(AppMessage.deviceNeedsLiDARDemoNotOpened.texts, [LiDARGate.demoNotOpened])
    }

    /// Round 2 of the blind review: a person without LiDAR who opened the demo found the needs-LiDAR screen again at
    /// every launch, since the choice lived only as long as the screen.
    func testOnceTheDemoWasOpenedTheAppOpensToTheProjects() {
        XCTAssertFalse(LiDARGate.showsNeedsLiDAR(.needsLiDAR, demoWasOpened: true))
        XCTAssertTrue(LiDARGate.showsNeedsLiDAR(.needsLiDAR, demoWasOpened: false))
        XCTAssertFalse(LiDARGate.showsNeedsLiDAR(.projects, demoWasOpened: false))
    }

    func testThePictureMatchesTheDevice() {
        XCTAssertEqual(LiDARGate.symbol(isPhone: true), "iphone")
        XCTAssertEqual(LiDARGate.symbol(isPhone: false), "ipad.landscape")
    }
}
