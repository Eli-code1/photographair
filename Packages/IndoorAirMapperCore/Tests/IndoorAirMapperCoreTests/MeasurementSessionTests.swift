import XCTest
import simd
@testable import IndoorAirMapperCore

final class MeasurementSessionTests: XCTestCase {
    func testStartsWithNoPointsAndAsksForPointA() {
        let session = MeasurementSession()
        XCTAssertEqual(session.stage, .noPoints)
        XCTAssertEqual(session.nextPointTitle, "Set Point A")
        XCTAssertNil(session.distanceMeters)
        XCTAssertNil(session.distanceText)
        XCTAssertFalse(session.canSave)
    }

    func testFirstPointSetsAThenAsksForB() {
        var session = MeasurementSession()
        XCTAssertTrue(session.setPoint(SIMD3<Float>(0, 0, 0)))
        XCTAssertEqual(session.stage, .pointA(SIMD3<Float>(0, 0, 0)))
        XCTAssertEqual(session.nextPointTitle, "Set Point B")
        XCTAssertFalse(session.canSave)
    }

    func testSecondPointCompletesTheMeasurement() {
        var session = MeasurementSession()
        session.setPoint(SIMD3<Float>(0, 0, 0))
        XCTAssertTrue(session.setPoint(SIMD3<Float>(0.612, 0, 0)))
        XCTAssertEqual(session.stage, .bothPoints(SIMD3<Float>(0, 0, 0), SIMD3<Float>(0.612, 0, 0)))
        XCTAssertNil(session.nextPointTitle)
        XCTAssertTrue(session.canSave)
        XCTAssertEqual(session.distanceText, "Distance: 0.612 m")
        XCTAssertEqual(session.distanceMeters ?? 0, 0.612, accuracy: 1e-5)
    }

    func testAThirdPointIsIgnoredUntilSavedOrDiscarded() {
        var session = MeasurementSession()
        session.setPoint(SIMD3<Float>(0, 0, 0))
        session.setPoint(SIMD3<Float>(1, 0, 0))
        XCTAssertFalse(session.setPoint(SIMD3<Float>(2, 0, 0)))
        XCTAssertEqual(session.stage, .bothPoints(SIMD3<Float>(0, 0, 0), SIMD3<Float>(1, 0, 0)))
    }

    func testDiscardReturnsToNoPoints() {
        var session = MeasurementSession()
        session.setPoint(SIMD3<Float>(0, 0, 0))
        session.setPoint(SIMD3<Float>(1, 0, 0))
        session.discard()
        XCTAssertEqual(session.stage, .noPoints)
    }

    func testNonFinitePointIsRefused() {
        var session = MeasurementSession()
        XCTAssertFalse(session.setPoint(SIMD3<Float>(.nan, 0, 0)))
        XCTAssertEqual(session.stage, .noPoints)
        session.setPoint(SIMD3<Float>(0, 0, 0))
        XCTAssertFalse(session.setPoint(SIMD3<Float>(0, .infinity, 0)))
        XCTAssertEqual(session.stage, .pointA(SIMD3<Float>(0, 0, 0)))
    }

    func testPointBAtTheSameSpotAsAIsRefused() {
        // A zero-length measurement is not a measurement; the editor would refuse it too.
        var session = MeasurementSession()
        session.setPoint(SIMD3<Float>(0.5, 0.5, 0.5))
        XCTAssertFalse(session.setPoint(SIMD3<Float>(0.5, 0.5, 0.5)))
        XCTAssertEqual(session.stage, .pointA(SIMD3<Float>(0.5, 0.5, 0.5)))
    }

    func testPointBCloserThanOneCentimeterToAIsRefused() {
        var session = MeasurementSession()
        session.setPoint(SIMD3<Float>(0, 0, 0))
        XCTAssertFalse(session.setPoint(SIMD3<Float>(0.009, 0, 0)))
        XCTAssertTrue(session.setPoint(SIMD3<Float>(0.011, 0, 0)))
        XCTAssertEqual(MeasurementSession.minimumDistanceMeters, 0.01)
        XCTAssertEqual(MeasurementSession.pointsTooCloseMessage, "The two points are in the same place. Aim at a different point.")
    }

    func testRecordedTrackingQualityIsTheWorseOfTheTwoPoints() {
        var session = MeasurementSession()
        XCTAssertNil(session.trackingQuality)
        session.setPoint(SIMD3<Float>(0, 0, 0), trackingQuality: .limited)
        session.setPoint(SIMD3<Float>(1, 0, 0), trackingQuality: .normal)
        XCTAssertEqual(session.trackingQuality, .limited)

        var normal = MeasurementSession()
        normal.setPoint(SIMD3<Float>(0, 0, 0), trackingQuality: .normal)
        normal.setPoint(SIMD3<Float>(1, 0, 0), trackingQuality: .normal)
        XCTAssertEqual(normal.trackingQuality, .normal)
    }

    func testDistanceTextAlwaysUsesThreeDecimalsAndAPoint() {
        XCTAssertEqual(MeasurementText.distance(0.6124), "Distance: 0.612 m")
        XCTAssertEqual(MeasurementText.distance(2), "Distance: 2.000 m")
        XCTAssertEqual(MeasurementText.distance(1234.5), "Distance: 1234.500 m")
    }
}
