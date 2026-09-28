import XCTest
@testable import IndoorAirMapperCore

/// The name of the app is written into files in several places. All of them take it from
/// `AppIdentity`, so a new name is one change.
final class AppIdentityTests: XCTestCase {
    func testNameForFilesIsTheNameWithoutWhatFileNamesCannotHold() {
        XCTAssertEqual(AppIdentity.name, "Indoor Air Mapper")
        XCTAssertEqual(AppIdentity.nameForFiles, "IndoorAirMapper")
        XCTAssertEqual(AppIdentity.nameForFiles(of: "Photograph Air"), "PhotographAir")
        XCTAssertEqual(AppIdentity.nameForFiles(of: "Café-Air 2!"), "CafeAir2")
        XCTAssertEqual(AppIdentity.nameForFiles(of: " / "), "App")
    }

    func testArchiveNameStartsWithTheNameOfTheApp() {
        XCTAssertEqual(ExportNaming.archivePrefix, AppIdentity.nameForFiles + "-")
        XCTAssertEqual(ExportNaming.archiveBaseName(projectName: "Engineering 214"), "\(AppIdentity.nameForFiles)-Engineering214")
    }

    func testReadmeIsHeadedWithTheNameOfTheAppAndUnderlinedToItsLength() throws {
        let readme = ExportReadme.text(projectName: "Engineering 214", appVersion: "1.0-test", exportedAt: Date(timeIntervalSince1970: 1_790_000_000))
        let lines = readme.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(lines.first, "\(AppIdentity.name) export")
        XCTAssertEqual(lines.dropFirst().first, String(repeating: "=", count: "\(AppIdentity.name) export".count))
    }

    func testTheThreeDimensionalFileNamesTheApp() {
        XCTAssertTrue(AnnotatedRoomSceneBuilder.documentation.hasPrefix("Made by \(AppIdentity.name)."))
    }
}
