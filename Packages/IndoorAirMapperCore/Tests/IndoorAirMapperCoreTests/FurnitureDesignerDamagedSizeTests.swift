import XCTest
import simd
@testable import IndoorAirMapperCore

/// A damaged room-geometry.json can give a piece of furniture any finite size. Review in 3D builds every object's
/// design when it opens, and the counts of a sofa's cushions, a shelf's boards and a staircase's steps were whole
/// numbers made from the size before their limits applied, so a huge one stopped the app.
final class FurnitureDesignerDamagedSizeTests: XCTestCase {
    private let huge: Float = 1e20

    func testAHugeObjectKeepsItsCountsWithinTheirLimits() {
        let cases: [(category: String, size: SIMD3<Float>, attributes: [String], variant: String, mostParts: Int)] = [
            ("stairs", SIMD3(1, huge, 1), [], "stairs", 40),
            ("stairs", SIMD3(1, .greatestFiniteMagnitude, 1), [], "stairs", 40),
            ("sofa", SIMD3(huge, 1, 1), [], "sofa", 4 + 6),
            ("storage", SIMD3(1, huge, 0.4), ["StorageType.shelf"], "shelf", 3 + 6),
        ]
        for item in cases {
            let model = FurnitureDesigner.model(category: item.category, size: item.size, attributes: item.attributes)
            XCTAssertEqual(model.variant, item.variant, item.category)
            XCTAssertFalse(model.parts.isEmpty, item.category)
            XCTAssertLessThanOrEqual(model.parts.count, item.mostParts, item.category)
        }
    }

    func testOrdinarySizesKeepTheirCounts() {
        XCTAssertEqual(FurnitureDesigner.model(category: "stairs", size: SIMD3(1, 1.8, 3), attributes: []).parts.count, 10)
        XCTAssertEqual(FurnitureDesigner.model(category: "sofa", size: SIMD3(2.2, 0.9, 0.9), attributes: []).parts.count, 4 + 3)
        XCTAssertEqual(FurnitureDesigner.model(category: "storage", size: SIMD3(0.8, 1.8, 0.35), attributes: []).parts.count, 3 + 6)
    }
}
