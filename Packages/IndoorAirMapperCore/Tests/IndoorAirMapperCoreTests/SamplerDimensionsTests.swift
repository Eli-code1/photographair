import XCTest
@testable import IndoorAirMapperCore

final class SamplerDimensionsTests: XCTestCase {
    func testApolloIsTheOwnersCaliperMeasurement() {
        let apollo = SamplerDimensions.apollo
        XCTAssertEqual(apollo.samplerType, "Apollo")
        XCTAssertEqual(apollo.widthMeters, 0.1105)
        XCTAssertEqual(apollo.depthMeters, 0.0635)
        // The caliper's 119 mm shell on its two 3 mm rubber strips (an estimate); on a tripod, on the 5 mm
        // tripod mount seen in the owner's video.
        XCTAssertEqual(apollo.heightMeters, 0.122)
        XCTAssertEqual(apollo.intakeHeightAboveBaseMeters, 0.067)
        XCTAssertEqual(apollo.onTripod?.heightMeters, 0.124)
        XCTAssertEqual(apollo.onTripod?.intakeHeightAboveBaseMeters, 0.069)
    }

    func testAerosolSenseMatchesTheSamplerCatalog() {
        XCTAssertEqual(SamplerDimensions.aerosolSense.samplerType, "AerosolSense")
        XCTAssertEqual(SamplerDimensions.aerosolSense.widthMeters, 0.356)
        XCTAssertEqual(SamplerDimensions.aerosolSense.depthMeters, 0.330)
        XCTAssertEqual(SamplerDimensions.aerosolSense.heightMeters, 0.368)
    }

    func testPlacementFootprintsComeFromTheDimensions() {
        let apollo = PlacementSamplerFootprint.forKind("apollo")
        XCTAssertEqual(apollo.widthMeters, 0.1105)
        XCTAssertEqual(apollo.depthMeters, 0.0635)
        XCTAssertEqual(PlacementSamplerFootprint.forKind("AerosolSense").depthMeters, 0.330)
        XCTAssertEqual(PlacementSamplerFootprint.known.map(\.samplerKind), SamplerDimensions.all.map(\.samplerType))
    }
}
