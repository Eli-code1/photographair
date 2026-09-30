import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 47, point 3: a slot diffuser is two or three dark lines close together. Made-up slots of
/// the size of the owner's (1.20 by 0.03 m, 0.05 m apart), in a ceiling at 2.7 m.
final class HVACSlotUnionTests: XCTestCase {
    private let middle = SIMD3<Float>(1, 2.7, -2)
    private let camera = SIMD3<Float>(1, 1.5, -0.5)

    /// A slot along world X, its middle `across` from `middle` along world Z.
    private func slot(across: Float, length: Float = 1.20, width: Float = 0.03, along: Float = 0) -> [SIMD3<Float>] {
        let c = middle + SIMD3(along, 0, across)
        return [c + SIMD3(-length / 2, 0, -width / 2), c + SIMD3(length / 2, 0, -width / 2), c + SIMD3(length / 2, 0, width / 2), c + SIMD3(-length / 2, 0, width / 2)]
    }

    /// Two slots 0.05 m apart: their middles are 0.08 m apart.
    func testTwoSlotsSideBySideAreOneOutlineOfAbout120By11Centimeters() throws {
        let outlines = VentOutlineMeasurement.measureJoined(cornerSets: [slot(across: -0.04), slot(across: 0.04)], tap: middle, cameraPosition: camera)
        let outline = try XCTUnwrap(outlines.first, "the tap between the slots is inside their union")
        XCTAssertEqual(max(outline.widthMeters, outline.heightMeters), 1.20, accuracy: 0.005)
        XCTAssertEqual(min(outline.widthMeters, outline.heightMeters), 0.11, accuracy: 0.005)
        XCTAssertLessThan(simd_distance(outline.center, middle), 0.005)
    }

    func testThreeSlotsAreOneOutline() throws {
        let outlines = VentOutlineMeasurement.measureJoined(cornerSets: [slot(across: -0.08), slot(across: 0), slot(across: 0.08)], tap: middle, cameraPosition: camera)
        let outline = try XCTUnwrap(outlines.first)
        XCTAssertEqual(min(outline.widthMeters, outline.heightMeters), 0.19, accuracy: 0.005)
        XCTAssertEqual(max(outline.widthMeters, outline.heightMeters), 1.20, accuracy: 0.005)
    }

    func testSlotsTooFarApartAreNotJoined() {
        // A gap of 0.12 m.
        let outlines = VentOutlineMeasurement.measureJoined(cornerSets: [slot(across: -0.075), slot(across: 0.075)], tap: middle, cameraPosition: camera)
        XCTAssertTrue(outlines.isEmpty, "the tap between two separate lines is inside neither")
    }

    func testSlotsOfDifferentLengthAreNotJoined() {
        let parts = [part(slot(across: -0.04)), part(slot(across: 0.04, length: 0.90))]
        XCTAssertEqual(HVACSlotUnion.groups(parts), [[0], [1]], "0.90 against 1.20 is more than 20 percent")
        let near = [part(slot(across: -0.04)), part(slot(across: 0.04, length: 1.05))]
        XCTAssertEqual(HVACSlotUnion.groups(near), [[0, 1]])
    }

    func testRectanglesThatAreNotLongAreNotJoinedSideBySide() {
        // Two grilles of 0.30 by 0.10 m (a ratio of 0.33), 0.05 m apart.
        let parts = [part(slot(across: -0.075, length: 0.30, width: 0.10)), part(slot(across: 0.075, length: 0.30, width: 0.10))]
        XCTAssertEqual(HVACSlotUnion.groups(parts), [[0], [1]])
    }

    func testSlotsThatDoNotLieBesideEachOtherAreNotJoined() {
        // One is shifted by half its length along the other: they lie in a row, not side by side.
        let parts = [part(slot(across: -0.04)), part(slot(across: 0.04, along: 0.60))]
        XCTAssertEqual(HVACSlotUnion.groups(parts), [[0], [1]])
    }

    func testCrossingLinesAreNotJoined() {
        let c = middle
        let crossing = [c + SIMD3(-0.015, 0, -0.6), c + SIMD3(0.015, 0, -0.6), c + SIMD3(0.015, 0, 0.6), c + SIMD3(-0.015, 0, 0.6)]
        XCTAssertEqual(HVACSlotUnion.groups([part(slot(across: 0)), part(crossing)]), [[0], [1]])
    }

    func testTheConstantsOfTheBrief() {
        XCTAssertEqual(HVACSlotUnion.maximumSlotRatio, 0.2)
        XCTAssertEqual(HVACSlotUnion.maximumGapMeters, 0.10)
        XCTAssertEqual(HVACSlotUnion.lengthTolerance, 0.2)
    }

    private func part(_ corners: [SIMD3<Float>]) -> HVACRectanglePart {
        let x = simd_normalize(corners[1] - corners[0]), y = simd_normalize(corners[3] - corners[0])
        let a = simd_distance(corners[0], corners[1]), b = simd_distance(corners[0], corners[3])
        let center = corners.reduce(.zero, +) / 4
        return HVACRectanglePart(center: center, normal: SIMD3(0, -1, 0), longAxis: a >= b ? x : y, longSide: max(a, b), shortSide: min(a, b), weight: 1)
    }
}
