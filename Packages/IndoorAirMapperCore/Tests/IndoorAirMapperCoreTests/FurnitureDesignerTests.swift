import XCTest
import simd
@testable import IndoorAirMapperCore

final class FurnitureDesignerTests: XCTestCase {
    /// Typical, small, and extreme boxes. Every design must stay inside each one.
    private let sizes: [SIMD3<Float>] = [
        SIMD3(1.6, 0.75, 0.9), SIMD3(0.5, 0.9, 0.5), SIMD3(2.0, 0.85, 0.95), SIMD3(1.5, 0.6, 2.0),
        SIMD3(0.8, 1.9, 0.4), SIMD3(0.6, 1.8, 0.7), SIMD3(0.6, 0.9, 0.6), SIMD3(1.2, 0.7, 0.1),
        SIMD3(0.12, 0.12, 0.12), SIMD3(3.0, 0.1, 0.2), SIMD3(0.1, 2.5, 0.1), SIMD3(4.0, 3.0, 4.0), SIMD3(0.02, 0.02, 0.02),
    ]
    private let attributeSets: [[String]] = [
        [], ["TableShapeType.circularElliptic"], ["TableType.coffee"], ["ChairLegType.star", "ChairArmType.existing"],
        ["ChairBackType.missing"], ["StorageType.shelf"], ["SofaType.lShaped"],
    ]

    private func bounds(of part: FurniturePart) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        let half: SIMD3<Float>
        switch part.shape {
        case let .box(size, _): half = size / 2
        case let .cylinder(radius, height): half = SIMD3(radius, height / 2, radius)
        }
        let rotation = part.rotationRadians == 0 ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) : simd_quatf(angle: part.rotationRadians, axis: part.rotationAxis)
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        for corner in 0..<8 {
            let sign = SIMD3<Float>(corner & 1 == 0 ? -1 : 1, corner & 2 == 0 ? -1 : 1, corner & 4 == 0 ? -1 : 1)
            let point = part.position + rotation.act(sign * half)
            low = simd_min(low, point)
            high = simd_max(high, point)
        }
        return (low, high)
    }

    func testEveryDesignStaysInsideItsBox() {
        for category in RoomObjectPresentation.knownCategories + ["piano"] {
            for size in sizes {
                for attributes in attributeSets {
                    let model = FurnitureDesigner.model(category: category, size: size, attributes: attributes)
                    XCTAssertFalse(model.parts.isEmpty, "\(category) \(size)")
                    for part in model.parts {
                        let box = bounds(of: part)
                        let limit = size / 2 + 1e-4
                        XCTAssertTrue(all(box.min .>= -limit) && all(box.max .<= limit), "\(category) \(model.variant) \(part.name) \(box) outside \(size)")
                        switch part.shape {
                        case let .box(partSize, _): XCTAssertTrue(partSize.min() >= 0 && partSize.x.isFinite && partSize.y.isFinite && partSize.z.isFinite, part.name)
                        case let .cylinder(radius, height): XCTAssertTrue(radius >= 0 && height >= 0, part.name)
                        }
                    }
                }
            }
        }
    }

    func testEachKnownCategoryHasItsOwnDesign() {
        let size = SIMD3<Float>(1.0, 1.0, 0.8)
        for category in RoomObjectPresentation.knownCategories {
            let model = FurnitureDesigner.model(category: category, size: size, attributes: [])
            XCTAssertNotEqual(model.variant, "generic", category)
            XCTAssertGreaterThan(model.parts.count, 1, category)
        }
        XCTAssertEqual(FurnitureDesigner.model(category: "piano", size: size, attributes: []).variant, "generic")
    }

    /// The review computes every object's design once, off the main actor, keyed by object ID.
    func testModelsForObjectsMatchTheSingleObjectDesign() throws {
        let objects = [
            RoomObject(category: "table", transform: .identity, dimensions: CodableVector3(x: 1.6, y: 0.75, z: 0.9)),
            RoomObject(category: "chair", transform: .identity, dimensions: CodableVector3(x: 0.5, y: 0.9, z: 0.5), attributes: ["ChairLegType.star"]),
        ]
        let models = FurnitureDesigner.models(for: objects)
        XCTAssertEqual(models.count, 2)
        for object in objects {
            XCTAssertEqual(models[object.id], FurnitureDesigner.model(category: object.category, size: object.dimensions.simd, attributes: object.attributes ?? []))
        }
        XCTAssertEqual(models[objects[1].id]?.variant, "swivelChair")
    }

    func testZeroSizeGivesTheGenericBox() {
        for size in [SIMD3<Float>(1, 0, 1), SIMD3(0, 0, 0), SIMD3(1, .nan, 1), SIMD3(-1, 1, 1)] {
            let model = FurnitureDesigner.model(category: "table", size: size, attributes: [])
            XCTAssertEqual(model.variant, "generic")
            XCTAssertEqual(model.parts.count, 1)
        }
    }

    func testVariantsFollowAttributesAndShape() {
        XCTAssertEqual(FurnitureDesigner.model(category: "table", size: SIMD3(1.0, 0.75, 1.05), attributes: ["TableShapeType.circularElliptic"]).variant, "roundTable")
        XCTAssertEqual(FurnitureDesigner.model(category: "table", size: SIMD3(1.6, 0.75, 0.9), attributes: ["TableShapeType.circularElliptic"]).variant, "table", "not round in plan")
        XCTAssertEqual(FurnitureDesigner.model(category: "table", size: SIMD3(1.2, 0.45, 0.6), attributes: []).variant, "coffeeTable")
        XCTAssertEqual(FurnitureDesigner.model(category: "chair", size: SIMD3(0.6, 1.0, 0.6), attributes: ["ChairLegType.star"]).variant, "swivelChair")
        XCTAssertEqual(FurnitureDesigner.model(category: "storage", size: SIMD3(0.8, 1.9, 0.35), attributes: []).variant, "shelf")
        XCTAssertEqual(FurnitureDesigner.model(category: "storage", size: SIMD3(0.8, 0.9, 0.5), attributes: []).variant, "cabinet")
        XCTAssertEqual(FurnitureDesigner.model(category: "television", size: SIMD3(1.2, 0.7, 0.06), attributes: []).variant, "wallTelevision")
        XCTAssertEqual(FurnitureDesigner.model(category: "television", size: SIMD3(1.2, 0.8, 0.3), attributes: []).variant, "standTelevision")
    }

    func testChairArmsAndSofaCushions() {
        let armchair = FurnitureDesigner.model(category: "chair", size: SIMD3(0.7, 0.9, 0.7), attributes: ["ChairArmType.existing"])
        XCTAssertEqual(armchair.parts.filter { $0.name.hasPrefix("arm") }.count, 2)
        XCTAssertTrue(FurnitureDesigner.model(category: "chair", size: SIMD3(0.5, 0.9, 0.5), attributes: []).parts.filter { $0.name.hasPrefix("arm") }.isEmpty)
        for (width, cushions) in [(Float(1.0), 1), (2.2, 3), (3.0, 4)] {
            let sofa = FurnitureDesigner.model(category: "sofa", size: SIMD3(width, 0.85, 0.9), attributes: [])
            XCTAssertEqual(sofa.parts.filter { $0.name.hasPrefix("cushion") }.count, cushions, "\(width) m sofa")
        }
    }

    func testStairsStepsAreAboutEighteenCentimeters() {
        let stairs = FurnitureDesigner.model(category: "stairs", size: SIMD3(1.0, 1.8, 2.5), attributes: [])
        XCTAssertEqual(stairs.parts.filter { $0.name.hasPrefix("step") }.count, 10)
    }

    func testMaterialsAreQuiet() {
        for material in FurnitureMaterial.allCases {
            XCTAssertNotNil(ColorHex.rgb(material.colorHex), material.rawValue)
            XCTAssertGreaterThanOrEqual(material.roughness, 0.4, "\(material) is matte")
        }
    }

    func testOpeningDesignsStayInsideTheOpening() {
        for kind in [SurfaceKind.door, .window] {
            for (width, height) in [(Float(0.9), Float(2.1)), (1.5, 1.2), (0.05, 0.05), (3, 0.3)] {
                let parts = FurnitureDesigner.openingParts(kind: kind, width: width, height: height, depth: 0.05)
                XCTAssertFalse(parts.isEmpty)
                for part in parts {
                    let box = bounds(of: part)
                    let limit = SIMD3<Float>(width, height, 0.05) / 2 + 1e-4
                    XCTAssertTrue(all(box.min .>= -limit) && all(box.max .<= limit), "\(kind) \(part.name) \(box)")
                }
            }
        }
        XCTAssertTrue(FurnitureDesigner.openingParts(kind: .window, width: 1.2, height: 1.2, depth: 0.05).contains { $0.material == .glass })
        XCTAssertTrue(FurnitureDesigner.openingParts(kind: .door, width: 0.9, height: 2.1, depth: 0.05).contains { $0.name == "handle" })
    }
}
