import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 50, point 3: a return or exhaust is drawn as a short draw: arrows into the grille from about one grille
/// width around it, inside a dotted ring of that radius, and nothing beyond the ring.
final class AirflowReturnDrawTests: XCTestCase {
    private func estimate(_ hvac: [HVACAnnotation]) throws -> AirflowEstimate {
        try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: hvac, includeStreamlines: true))
    }

    private func sink(_ type: HVACType, width: Double?, height: Double?) throws -> HVACAnnotation {
        var vent = try AirflowTestRooms.vent(type, at: SIMD3(3.99, 2.2, 0), surfaceNormal: SIMD3(-1, 0, 0))
        vent.widthMeters = width
        vent.heightMeters = height
        return vent
    }

    func testTheRingIsTheLongerSideOfTheGrille() throws {
        let cases: [(Double?, Double?, Float)] = [(1.26, 0.14, 1.26), (0.3, 0.2, 0.3), (0.14, 0.1, 0.3), (nil, nil, 0.3)]
        for (width, height, radius) in cases {
            let vent = try sink(.returnAir, width: width, height: height)
            let rings = try XCTUnwrap(try estimate([vent]).drawRings)
            XCTAssertEqual(rings.count, 1)
            let ring = try XCTUnwrap(rings.first)
            XCTAssertEqual(ring.hvacID, vent.id)
            XCTAssertEqual(ring.radiusMeters, radius, accuracy: 1e-5, "\(String(describing: width))")
            XCTAssertEqual(ring.center.simd, vent.transform.position)
            XCTAssertEqual(simd_distance(ring.normal.simd, SIMD3(-1, 0, 0)), 0, accuracy: 1e-5)
        }
    }

    func testAnExhaustGetsItsRingAndASupplyNone() throws {
        let exhaust = try sink(.exhaust, width: 0.3, height: 0.3)
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, 0), pattern: .fourWay)
        let result = try estimate([exhaust, supply])
        XCTAssertEqual(result.drawRings?.map(\.hvacID), [exhaust.id])
    }

    func testNothingOfTheReturnIsDrawnBeyondItsRing() throws {
        let vent = try sink(.returnAir, width: 1.26, height: 0.14)
        let result = try estimate([vent])
        let ring = try XCTUnwrap(result.drawRings?.first)
        let intake = result.arrows.filter { $0.hvacID == vent.id }
        XCTAssertFalse(intake.isEmpty)
        for arrow in intake {
            XCTAssertLessThanOrEqual(simd_distance(arrow.origin.simd, ring.center.simd), ring.radiusMeters + 1e-4)
            let tip = arrow.origin.simd + simd_normalize(arrow.direction.simd) * (arrow.lengthMeters ?? 0)
            XCTAssertLessThan(simd_distance(tip, ring.center.simd), ring.radiusMeters)
        }
        XCTAssertTrue(result.streamlines.isEmpty, "a return alone draws no lines")
    }

    func testOldFilesWithoutRingsStillDecode() throws {
        let json = #"{"label":"Estimated Air Movement","provenance":{"method":"qualitativePotentialField","estimated":true,"measured":false},"arrows":[],"streamlines":[],"generatedAt":"2026-09-27T10:00:00Z"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AirflowEstimate.self, from: Data(json.utf8)).drawRings)
    }
}
