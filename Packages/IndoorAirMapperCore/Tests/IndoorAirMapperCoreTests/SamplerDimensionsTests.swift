import XCTest
@testable import IndoorAirMapperCore

final class SamplerDimensionsTests: XCTestCase {
    func testApolloIsTheOwnersCaliperMeasurement() {
        let apollo = SamplerDimensions.apollo
        XCTAssertEqual(apollo.samplerType, "Apollo")
        XCTAssertEqual(apollo.widthMeters, 0.1105)
        XCTAssertEqual(apollo.depthMeters, 0.0635)
        XCTAssertEqual(apollo.heightMeters, 0.119)
    }

    func testAerosolSenseFootprintIsKept() {
        XCTAssertEqual(SamplerDimensions.aerosolSense.samplerType, "AerosolSense")
        XCTAssertEqual(SamplerDimensions.aerosolSense.widthMeters, 0.33)
        XCTAssertEqual(SamplerDimensions.aerosolSense.depthMeters, 0.36)
    }

    func testPlacementFootprintsComeFromTheDimensions() {
        let apollo = PlacementSamplerFootprint.forKind("apollo")
        XCTAssertEqual(apollo.widthMeters, 0.1105)
        XCTAssertEqual(apollo.depthMeters, 0.0635)
        XCTAssertEqual(PlacementSamplerFootprint.forKind("AerosolSense").depthMeters, 0.36)
        XCTAssertEqual(PlacementSamplerFootprint.known.map(\.samplerKind), SamplerDimensions.all.map(\.samplerType))
    }
}
