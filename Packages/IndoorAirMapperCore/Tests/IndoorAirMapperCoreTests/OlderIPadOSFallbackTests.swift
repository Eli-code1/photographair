import XCTest
@testable import IndoorAirMapperCore

/// Audit TEST-7: the app allows iPadOS 18, and every simulator the gate runs is iPadOS 26 or newer, so the app's
/// `if #available(iOS 26...)` fallbacks never run in a test. Their app side is a line or two each; what they hand to the
/// package is checked here, branch by branch, with the values those branches pass.
final class OlderIPadOSFallbackTests: XCTestCase {
    /// `RoomPlaceNamer.lookUp`, before iPadOS 26: `CLGeocoder`'s placemark gives a number, a street and a locality, and
    /// no short address (MapKit's reverse geocoding request is iPadOS 26 only).
    func testThePlaceNameFromTheOlderGeocoderReadsAsOnNewerSystems() {
        let location = RoomLocation(latitude: 43.0731, longitude: -89.4012, horizontalAccuracyMeters: 5, isApproximate: false, takenAt: Date(timeIntervalSince1970: 0))
        let olderSystem = PlaceNameParts(number: "1234", street: "Main St", town: "Madison")
        XCTAssertEqual(RoomPlaceName.text(from: RoomPlaceName.parts(olderSystem, for: location)), "1234 Main St, Madison")
        // A placemark without a number or street still names the town.
        XCTAssertEqual(RoomPlaceName.text(from: PlaceNameParts(town: "Madison")), "Madison")
        // An approximate location keeps only the town, whichever geocoder answered.
        var approximate = location
        approximate.isApproximate = true
        XCTAssertEqual(RoomPlaceName.text(from: RoomPlaceName.parts(olderSystem, for: approximate)), "Madison")
    }

    /// `AppleIntelligencePlacementReasoner.makeIfSupported`, before iPadOS 26: no reasoner. Placement then says the
    /// on-device model isn't there and suggests nothing (no rule-based fallback, by design), and the facts still come.
    func testWithoutTheOnDeviceModelPlacementSuggestsNothingAndSaysWhy() async throws {
        let room = try PlacementTestRooms.smallRoom()
        let result = await SamplerPlacementAdvisor.advise(
            roomID: PlacementTestRooms.roomID, geometry: room.geometry, annotations: room.annotations,
            samplerKind: "Apollo", reasoner: nil, now: PlacementTestRooms.date
        )
        XCTAssertEqual(result.status, .reasonerUnavailable)
        XCTAssertFalse(result.facts.candidates.isEmpty)
        XCTAssertTrue(PlacementReasonerError.systemTooOld.meansUnavailable)
        XCTAssertTrue(PlacementReasonerError.systemTooOld.plainReason.contains("iPadOS 26"))
    }

    /// `AppleIntelligenceVentTypeSuggester`, before iPadOS 26: the rules' suggestion with the reason `systemTooOld`.
    func testWithoutTheOnDeviceModelVentTypesComeFromTheRulesAndSaySo() {
        let text = VentSuggestionText.availability(.systemTooOld)
        XCTAssertTrue(text.contains("built-in rules"), text)
        XCTAssertFalse(text.contains("\u{2014}"), text)
        XCTAssertTrue(VentSuggestionAvailability.allCases.contains(.systemTooOld))
    }
}
