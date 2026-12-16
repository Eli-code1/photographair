import XCTest
@testable import IndoorAirMapperCore

/// Which screen a debug build opens: the camera-only test or the ordinary app. Until 2026-12-15 every debug build
/// opened the camera-only test, so the ordinary app couldn't be reached in a debug build, in UI tests or on a LiDAR iPad.
final class CameraOnlyTestLaunchTests: XCTestCase {
    func testAnIPhoneWithoutLiDAROpensTheTestFromTheHomeScreen() {
        XCTAssertTrue(CameraOnlyTestLaunch.opens(isDebugBuild: true, arguments: [], hasLiDAR: false, isSimulator: false))
    }

    func testAnIPadWithLiDAROpensTheOrdinaryApp() {
        XCTAssertFalse(CameraOnlyTestLaunch.opens(isDebugBuild: true, arguments: [], hasLiDAR: true, isSimulator: false))
    }

    func testTheLaunchSettingOpensTheTestOnAnyDevice() {
        XCTAssertTrue(CameraOnlyTestLaunch.opens(isDebugBuild: true, arguments: ["-rgbPrototype"], hasLiDAR: true, isSimulator: false))
        XCTAssertTrue(CameraOnlyTestLaunch.opens(isDebugBuild: true, arguments: ["-rgbPrototype"], hasLiDAR: false, isSimulator: true))
    }

    func testTheSimulatorOpensTheOrdinaryApp() {
        XCTAssertFalse(CameraOnlyTestLaunch.opens(isDebugBuild: true, arguments: [], hasLiDAR: false, isSimulator: true))
    }

    func testUITestsAlwaysOpenTheOrdinaryApp() {
        XCTAssertFalse(CameraOnlyTestLaunch.opens(isDebugBuild: true, arguments: ["-uiTestingTemporaryDiskStore"], hasLiDAR: false, isSimulator: false))
        XCTAssertFalse(CameraOnlyTestLaunch.opens(isDebugBuild: true, arguments: ["-uiTestingTemporaryDiskStore", "-rgbPrototype"], hasLiDAR: false, isSimulator: true))
    }

    func testAReleaseBuildNeverOpensTheTest() {
        XCTAssertFalse(CameraOnlyTestLaunch.opens(isDebugBuild: false, arguments: ["-rgbPrototype"], hasLiDAR: false, isSimulator: false))
    }
}
