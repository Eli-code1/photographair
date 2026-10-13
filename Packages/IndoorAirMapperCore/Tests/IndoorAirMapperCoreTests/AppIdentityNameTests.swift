import XCTest
@testable import IndoorAirMapperCore

/// The app is built under two names from the same code. Its texts take the name the iPad shows.
final class AppIdentityNameTests: XCTestCase {
    func testTheNameIsTheOneShownUnderTheIcon() {
        XCTAssertEqual(AppIdentity.name(shownUnderTheIcon: "PhotographAir"), "PhotographAir")
        XCTAssertEqual(AppIdentity.name(shownUnderTheIcon: "  PhotographAir \n"), "PhotographAir")
    }

    func testWithoutSuchANameItIsTheNameOfTheTestApp() {
        XCTAssertEqual(AppIdentity.name(shownUnderTheIcon: nil), "Indoor Air Mapper")
        XCTAssertEqual(AppIdentity.name(shownUnderTheIcon: "   "), "Indoor Air Mapper")
        XCTAssertEqual(AppIdentity.name, "Indoor Air Mapper", "the tests of the package have no name under an icon")
    }

    func testTheTextsForTheUserCarryTheName() {
        let denied = ScanError.cameraPermissionDenied.errorDescription ?? ""
        XCTAssertTrue(denied.contains(AppIdentity.screenName), denied)
        XCTAssertFalse(denied.contains("\\("), "the name was not put into the text: \(denied)")
    }
}
