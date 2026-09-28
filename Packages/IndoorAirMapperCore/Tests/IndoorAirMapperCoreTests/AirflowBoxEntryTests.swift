import XCTest
import simd
@testable import IndoorAirMapperCore

/// Which face a segment enters a box through when the answer is not obvious: through an edge,
/// through a corner, or from a start point that lies on a face.
final class AirflowBoxEntryTests: XCTestCase {
    private let box = AirflowBox(minimum: SIMD3(0, 0, 0), maximum: SIMD3(1, 1, 1))

    func testEntryThroughAFaceNamesThatFace() throws {
        let entry = try XCTUnwrap(box.entry(from: SIMD3(-1, 0.5, 0.5), to: SIMD3(1, 0.5, 0.5)))
        XCTAssertEqual(entry.parameter, 0.5)
        XCTAssertEqual(entry.normal, SIMD3(-1, 0, 0))
    }

    func testEntryThroughAnEdgeNamesTheFaceOfTheEarlierAxis() throws {
        // The segment meets the faces x = 0 and y = 0 at the same fraction.
        let entry = try XCTUnwrap(box.entry(from: SIMD3(-1, -1, 0.5), to: SIMD3(1, 1, 0.5)))
        XCTAssertEqual(entry.parameter, 0.5)
        XCTAssertEqual(entry.normal, SIMD3(-1, 0, 0), "x comes before y")
    }

    func testEntryThroughACornerNamesTheFaceOfTheEarliestAxis() throws {
        let entry = try XCTUnwrap(box.entry(from: SIMD3(2, 2, 2), to: SIMD3(0, 0, 0)))
        XCTAssertEqual(entry.parameter, 0.5)
        XCTAssertEqual(entry.normal, SIMD3(1, 0, 0), "x comes before y and z")
    }

    func testStartOnAFaceCountsAsAStartInside() throws {
        let start = SIMD3<Float>(0, 0.5, 0.5)
        let end = SIMD3<Float>(1, 0.5, 0.5)
        let entry = try XCTUnwrap(box.entry(from: start, to: end))
        XCTAssertEqual(entry.parameter, 0)
        XCTAssertEqual(entry.normal, start - end, "no face is named, the normal points back along the segment")
    }
}
