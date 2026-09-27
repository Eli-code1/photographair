import XCTest
@testable import IndoorAirMapperCore

final class ProjectCardFormatterTests: XCTestCase {
    func testZeroRoomsAndZeroSamplersArePlural() {
        XCTAssertEqual(ProjectCardFormatter.subtitle(roomCount: 0, samplerCount: 0), "0 rooms • 0 samplers")
    }

    func testOneRoomAndOneSamplerAreSingular() {
        XCTAssertEqual(ProjectCardFormatter.subtitle(roomCount: 1, samplerCount: 1), "1 room • 1 sampler")
    }

    func testTwoRoomsAndTwoSamplersArePlural() {
        XCTAssertEqual(ProjectCardFormatter.subtitle(roomCount: 2, samplerCount: 2), "2 rooms • 2 samplers")
    }

    func testMixedCountsPluralizeIndependently() {
        XCTAssertEqual(ProjectCardFormatter.subtitle(roomCount: 1, samplerCount: 2), "1 room • 2 samplers")
        XCTAssertEqual(ProjectCardFormatter.subtitle(roomCount: 2, samplerCount: 1), "2 rooms • 1 sampler")
    }

    func testSummaryOverloadUsesItsCounts() {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let project = Project(name: "Engineering 214", date: date, createdAt: date, updatedAt: date)
        let summary = ProjectSummary(project: project, roomCount: 1, samplerCount: 2, hvacCount: 5)
        XCTAssertEqual(ProjectCardFormatter.subtitle(for: summary), "1 room • 2 samplers")
    }
}
