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
        XCTAssertEqual(LiDARGate.title, "PhotographAir needs LiDAR")
    }
}
