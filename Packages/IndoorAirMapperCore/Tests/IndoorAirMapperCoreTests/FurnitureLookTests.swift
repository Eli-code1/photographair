import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 45, point 5: furniture that does not hide the room. The tester: "too many chairs in view,
/// turn off furniture and hard to see tables".
final class FurnitureLookTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)

    private func object(_ category: String, at position: SIMD3<Float>, size: SIMD3<Float>) throws -> RoomObject {
        RoomObject(category: category, transform: try SpatialTransform(translation: position), dimensions: CodableVector3(size))
    }

    private func room(chairs: Int) throws -> (RoomGeometry, table: RoomObject, storage: RoomObject) {
        let demo = DemoClassroom.make(now: date).geometry
        let table = try XCTUnwrap(demo.objects.first { $0.category == "table" })
        let storage = try XCTUnwrap(demo.objects.first { $0.category == "storage" })
        let seats = try (0..<chairs).map { index in
            try object("chair", at: SIMD3(-2 + Float(index) * 0.6, 0.45, -1.5), size: SIMD3(0.45, 0.9, 0.45))
        }
        return (RoomGeometry(source: .fixture, surfaces: demo.surfaces, objects: [table, storage] + seats, capturedAt: date), table, storage)
    }

    private func sampler(on top: RoomObject) throws -> SamplerAnnotation {
        let topY = top.transform.position.y + top.dimensions.y / 2
        return SamplerAnnotation(
            samplerID: "AE-9",
            transform: try SpatialTransform(translation: SIMD3(top.transform.position.x, topY + 0.37, top.transform.position.z)),
            surfaceNormal: CodableVector3(x: 0, y: 1, z: 0),
            createdAt: date,
            updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    // MARK: The menu "Show"

    func testChairsHaveTheirOwnSwitchAndBothAreOnByDefault() {
        XCTAssertEqual(ReviewLayer.allCases.map(\.title), ["Walls", "Doors", "Windows", "Furniture", "Chairs", "Samplers", "Vents", "CO2 sensors", "Airflow estimate"])
        XCTAssertEqual(ReviewLayer.chairs.sceneCategories, ["chairs"])
        let visibility = ReviewLayerVisibility()
        XCTAssertTrue(visibility.isVisible(.furniture))
        XCTAssertTrue(visibility.isVisible(.chairs))
    }

    // MARK: Faint chairs

    func testSixChairsKeepTheirLookSevenAreFaint() throws {
        XCTAssertEqual(FurnitureLookRule.faintChairsAboveCount, 6)
        let six = try room(chairs: 6).0
        let seven = try room(chairs: 7).0
        XCTAssertFalse(FurnitureLookRule.chairsAreFaint(six))
        XCTAssertTrue(FurnitureLookRule.chairsAreFaint(seven))
        let visibility = ReviewLayerVisibility()
        for chair in six.objects where chair.category == "chair" {
            XCTAssertEqual(FurnitureLookRule.drawing(of: chair, in: six, samplers: [], visibility: visibility, ceilingIsTarget: false), .normal)
        }
        for chair in seven.objects where chair.category == "chair" {
            XCTAssertEqual(FurnitureLookRule.drawing(of: chair, in: seven, samplers: [], visibility: visibility, ceilingIsTarget: false), .faint)
        }
        // Tables and the rest keep their look.
        for other in seven.objects where other.category != "chair" {
            XCTAssertEqual(FurnitureLookRule.drawing(of: other, in: seven, samplers: [], visibility: visibility, ceilingIsTarget: false), .normal)
        }
    }

    func testFaintIsSeeThroughAndAChoiceOfTheController() {
        XCTAssertGreaterThan(FurnitureLookRule.faintOpacity, 0.1)
        XCTAssertLessThan(FurnitureLookRule.faintOpacity, 0.5)
        XCTAssertTrue(FurnitureLookRule.showsIcon(.normal))
        XCTAssertFalse(FurnitureLookRule.showsIcon(.faint), "a faint piece has no icon label")
    }

    func testChairsOffHidesChairsAndLeavesTheTables() throws {
        let (geometry, table, _) = try room(chairs: 3)
        var visibility = ReviewLayerVisibility()
        visibility.set(.chairs, visible: false)
        let drawings = FurnitureLookRule.drawings(geometry: geometry, samplers: [], visibility: visibility, ceilingIsTarget: false)
        XCTAssertEqual(drawings[table.id], .normal)
        for chair in geometry.objects where chair.category == "chair" {
            XCTAssertEqual(drawings[chair.id], .hidden)
        }
    }

    // MARK: Tops that a sampler stands on

    func testFurnitureOffKeepsATopWithASamplerOnItFaint() throws {
        let (geometry, table, storage) = try room(chairs: 2)
        var visibility = ReviewLayerVisibility()
        visibility.set(.furniture, visible: false)
        let drawings = FurnitureLookRule.drawings(geometry: geometry, samplers: [try sampler(on: table)], visibility: visibility, ceilingIsTarget: false)
        XCTAssertEqual(drawings[table.id], .faint, "the table a sampler stands on stays")
        XCTAssertEqual(drawings[storage.id], .hidden)
        for chair in geometry.objects where chair.category == "chair" {
            XCTAssertEqual(drawings[chair.id], .normal, "chairs have their own switch")
        }
    }

    func testTheCeilingAsTargetDrawsAllFurnitureFaint() throws {
        let (geometry, table, _) = try room(chairs: 2)
        let drawings = FurnitureLookRule.drawings(geometry: geometry, samplers: [], visibility: ReviewLayerVisibility(), ceilingIsTarget: true)
        XCTAssertEqual(drawings[table.id], .faint)
        XCTAssertTrue(drawings.values.allSatisfy { $0 == .faint })
    }

    // MARK: Table tops

    func testTableTopsAreDrawnALittleStronger() throws {
        let table = FurnitureDesigner.model(category: "table", size: SIMD3(1.6, 0.75, 0.8), attributes: [])
        XCTAssertEqual(table.parts.first { $0.name == "top" }?.material, .tableTop)
        let round = FurnitureDesigner.model(category: "table", size: SIMD3(1, 0.75, 1), attributes: ["TableShapeType.circularElliptic"])
        XCTAssertEqual(round.parts.first { $0.name == "top" }?.material, .tableTop)
        let wood = try XCTUnwrap(ColorHex.rgb(FurnitureMaterial.wood.colorHex))
        let top = try XCTUnwrap(ColorHex.rgb(FurnitureMaterial.tableTop.colorHex))
        // Darker than the wood of today, so it stands out against the grey floor.
        XCTAssertLessThan(top.sum(), wood.sum())
    }

    // MARK: The line under "Show"

    func testTheLineUnderShowIsPlainAndCalm() {
        XCTAssertEqual(AppMessage.reviewChairsDrawnFaint.kind, .information)
        XCTAssertEqual(AppMessage.reviewChairsDrawnFaint.texts, [FurnitureLookRule.chairsFaintNote])
        XCTAssertFalse(FurnitureLookRule.chairsFaintNote.contains("\u{2014}"))
        XCTAssertLessThan(FurnitureLookRule.chairsFaintNote.count, 60)
    }
}
