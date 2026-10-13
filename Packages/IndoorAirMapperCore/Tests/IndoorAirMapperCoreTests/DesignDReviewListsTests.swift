import XCTest
import simd
@testable import IndoorAirMapperCore

/// Design batch D, point 4 (review D, rank 11, J7, J10, J12): the 3D review's lists in words.
final class DesignDReviewListsTests: XCTestCase {
    private let english = Locale(identifier: "en_US")
    private let date = Date(timeIntervalSince1970: 0)

    private func vent(at position: SIMD3<Float>, normal: SIMD3<Float>?, width: Double? = nil, height: Double? = nil) -> HVACAnnotation {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4(position, 1)
        let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        var hvac = HVACAnnotation(type: .supply, transform: try! SpatialTransform(validating: matrix), detectionMethod: .manual, detectionScore: nil, userConfirmed: true, createdAt: date, updatedAt: date, provenance: provenance)
        hvac.surfaceNormal = normal.map(CodableVector3.init)
        hvac.widthMeters = width
        hvac.heightMeters = height
        return hvac
    }

    func testAVentRowSaysWhereItIsAndHowBig() {
        let ceiling = vent(at: SIMD3(1, 3, 1), normal: SIMD3(0, -1, 0), width: 0.3, height: 0.3)
        XCTAssertEqual(ReviewListText.ventLine(ceiling, floorY: 0), "On the ceiling, 30 × 30 cm")
        let low = vent(at: SIMD3(1, 0.3, 1), normal: SIMD3(1, 0, 0))
        XCTAssertEqual(ReviewListText.ventLine(low, floorY: 0), "Low on a wall")
        let high = vent(at: SIMD3(1, 2.4, 1), normal: SIMD3(1, 0, 0), width: 0.4, height: 0.2)
        XCTAssertEqual(ReviewListText.ventLine(high, floorY: 0), "High on a wall, 40 × 20 cm")
        let middle = vent(at: SIMD3(1, 1.2, 1), normal: SIMD3(0, 0, 1))
        XCTAssertEqual(ReviewListText.ventLine(middle, floorY: 0), "On a wall")
        let floor = vent(at: SIMD3(1, 0, 1), normal: SIMD3(0, 1, 0))
        XCTAssertEqual(ReviewListText.ventLine(floor, floorY: 0), "On the floor")
    }

    func testAVentRowNeverShowsNumbersOfThePosition() {
        let unknown = vent(at: SIMD3(0.5, 1.12, 0.1), normal: nil)
        let line = ReviewListText.ventLine(unknown, floorY: nil)
        XCTAssertFalse(line.contains("X "), line)
        XCTAssertEqual(line, "Place not known")
    }

    func testASamplerRowSaysTypeStandAndHeight() {
        let onTable = SamplerDrawingPlan(stance: .standingOnSurface, support: SamplerSupport(name: "Table", topY: 0.75), storedPosition: .zero, drawnIntake: .zero, drawnBaseY: 0.75, markedHeightMeters: 0.9, drawnIntakeHeightMeters: 1.12, yawRadians: 0, facingIsSet: true)
        XCTAssertEqual(ReviewListText.samplerLine(type: "AerosolSense", plan: onTable, heightAboveFloorMeters: 0.9, locale: english), "AerosolSense, on the table, 1.12 m")
        let tripod = SamplerDrawingPlan(stance: .onStand, support: SamplerSupport(name: "floor", topY: 0), storedPosition: .zero, drawnIntake: .zero, drawnBaseY: 0, markedHeightMeters: 1.2, drawnIntakeHeightMeters: 1.2, yawRadians: 0, facingIsSet: true)
        XCTAssertEqual(ReviewListText.samplerLine(type: "Apollo", plan: tripod, heightAboveFloorMeters: 1.2, locale: english), "Apollo, on a tripod, 1.20 m")
        let onFloor = SamplerDrawingPlan(stance: .standingOnSurface, support: SamplerSupport(name: "floor", topY: 0), storedPosition: .zero, drawnIntake: .zero, drawnBaseY: 0, markedHeightMeters: 0.2, drawnIntakeHeightMeters: 0.2, yawRadians: 0, facingIsSet: true)
        XCTAssertEqual(ReviewListText.samplerLine(type: "Apollo", plan: onFloor, heightAboveFloorMeters: 0.2, locale: english), "Apollo, on the floor, 0.20 m")
    }

    func testASamplerWithoutAModelOrTypeStillReadsInWords() {
        XCTAssertEqual(ReviewListText.samplerLine(type: nil, plan: nil, heightAboveFloorMeters: 1.0, locale: english), "Sampler, 1.00 m")
        XCTAssertEqual(ReviewListText.samplerLine(type: "Other pump", plan: nil, heightAboveFloorMeters: nil, locale: english), "Other pump")
    }

    func testTheRoomTabIsOnePlainListOfValues() {
        let dimensions = DemoClassroom.make(now: date).geometry.dimensions!
        let rows = ReviewListText.roomRows(dimensions, locale: english)
        XCTAssertEqual(rows.map(\.label), ["Size", "Floor area", "Volume"])
        XCTAssertEqual(rows[0].value, ReviewInspectorFormatter.roomSizeLine(dimensions, locale: english))
    }

    func testTheRowWordsAreInTheTable() {
        let words = AppMessage.reviewWords.texts
        for surface in [HVACSurfaceContext.ceiling, .upperWall, .lowerWall, .floor, .unknown] {
            XCTAssertTrue(words.contains(ReviewListText.place(surface)), ReviewListText.place(surface))
        }
        XCTAssertTrue(words.contains(ReviewListText.wall))
    }

    func testTheTitleIsTheRoomsName() {
        XCTAssertEqual(ReviewListText.title(roomName: "Classroom 101"), "Classroom 101")
        XCTAssertEqual(ReviewListText.title(roomName: nil), "Room")
        XCTAssertEqual(ReviewListText.title(roomName: "  "), "Room")
    }
}
