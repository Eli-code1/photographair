import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b85: a sampler put on a bed sits on the mattress, not in the air at the top of the bed's
/// scanned box (which reaches the top of the headboard). The owner: "it puts it on the bed not
/// above the bed". The demo classroom (walls at x = +/-4 and z = +/-3, the table at the middle,
/// the storage unit at (-3.5, 0.9, 2.5)) with a bed, a sofa, and a chair added:
///
/// | Object | Center | Size (x, y, z) | Drawn tops |
/// |---|---|---|---|
/// | Bed | (2.5, 0.5, 0) | 1.6, 1.0, 2.0 | headboard 1.0 (z -1.0 to -0.92), pillows 0.6, mattress 0.5 |
/// | Sofa | (-2.5, 0.425, -1.5) | 2.0, 0.85, 0.9 | back 0.85 (z -1.95 to -1.752), cushions 0.425 |
/// | Chair | (0, 0.45, -2.2) | 0.5, 0.9, 0.5 | back 0.9 (z -2.45 to -2.39), seat 0.45 |
final class SitOnFurnitureTests: XCTestCase {
    private let down = SIMD3<Float>(0, -1, 0)

    private func object(_ category: String, at position: SIMD3<Float>, size: SIMD3<Float>, turn: Float = 0, attributes: [String]? = nil) throws -> RoomObject {
        var matrix = simd_float4x4(simd_quatf(angle: turn, axis: SIMD3(0, 1, 0)))
        matrix.columns.3 = SIMD4(position, 1)
        return RoomObject(category: category, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(size), attributes: attributes)
    }

    private func room(_ extra: [RoomObject]) -> RoomGeometry {
        var geometry = DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry
        geometry.objects += extra
        return geometry
    }

    private var bed: RoomObject { get throws { try object("bed", at: SIMD3(2.5, 0.5, 0), size: SIMD3(1.6, 1.0, 2.0)) } }
    private var sofa: RoomObject { get throws { try object("sofa", at: SIMD3(-2.5, 0.425, -1.5), size: SIMD3(2.0, 0.85, 0.9)) } }
    private var chair: RoomObject { get throws { try object("chair", at: SIMD3(0, 0.45, -2.2), size: SIMD3(0.5, 0.9, 0.5)) } }
    private var furnished: RoomGeometry { get throws { room([try bed, try sofa, try chair]) } }

    private func landed(from origin: SIMD3<Float>, toward point: SIMD3<Float>, _ surface: PlacementSurface?, plan: Bool = false, in geometry: RoomGeometry, file: StaticString = #filePath, line: UInt = #line) throws -> RoomModelHit {
        let result = PlacementTargeting.target(origin: origin, direction: point - origin, surface: surface, geometry: geometry, isPlanView: plan)
        guard case .hit(let hit) = result else {
            XCTFail("expected a hit, got \(result)", file: file, line: line)
            throw XCTSkip("no hit")
        }
        return hit
    }

    private func fromAbove(_ x: Float, _ z: Float, _ surface: PlacementSurface? = .tableOrShelf, in geometry: RoomGeometry, file: StaticString = #filePath, line: UInt = #line) throws -> RoomModelHit {
        try landed(from: SIMD3(x, 12, z), toward: SIMD3(x, 0, z), surface, plan: true, in: geometry, file: file, line: line)
    }

    private func assertOn(_ hit: RoomModelHit, _ category: String, at expected: SIMD3<Float>, accuracy: Float = 1e-3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(hit.position.x, expected.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(hit.position.y, expected.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(hit.position.z, expected.z, accuracy: accuracy, file: file, line: line)
        guard case .object(let landedOn, _, .top) = hit.target else { return XCTFail("\(hit.target)", file: file, line: line) }
        XCTAssertEqual(landedOn, category, file: file, line: line)
        XCTAssertEqual(hit.normal.y, 1, accuracy: 1e-4, file: file, line: line)
    }

    // MARK: A bed

    func testATapFromTopOverTheMattressLandsOnTheMattress() throws {
        assertOn(try fromAbove(2.5, 0.3, in: try furnished), "bed", at: SIMD3(2.5, 0.5, 0.3))
        assertOn(try fromAbove(1.9, 0.9, in: try furnished), "bed", at: SIMD3(1.9, 0.5, 0.9))
    }

    func testATapOverAPillowLandsOnThePillow() throws {
        assertOn(try fromAbove(2.9, -0.7, in: try furnished), "bed", at: SIMD3(2.9, 0.6, -0.7))
    }

    func testATapOnTheHeadboardStripLandsOnTheHeadboardTop() throws {
        assertOn(try fromAbove(2.5, -0.96, in: try furnished), "bed", at: SIMD3(2.5, 1.0, -0.96))
    }

    func testATapAtAnAngleThroughTheTopOfTheBoxLandsOnTheMattress() throws {
        // The ray crosses the top of the box at z = 0.5, 0.5 m above the mattress.
        let hit = try landed(from: SIMD3(2.5, 2.5, 2.0), toward: SIMD3(2.5, 0.5, 0), .tableOrShelf, in: try furnished)
        assertOn(hit, "bed", at: SIMD3(2.5, 0.5, 0))
        XCTAssertEqual(hit.distance, simd_distance(SIMD3(2.5, 2.5, 2.0), SIMD3(2.5, 0.5, 0)), accuracy: 1e-3)
    }

    func testATapAtALowAngleThroughTheFrontOfTheBoxLandsOnTheMattress() throws {
        // From the foot of the bed the ray enters the box through its front, never through its top.
        let hit = try landed(from: SIMD3(2.5, 1.6, 2.5), toward: SIMD3(2.5, 0.5, 0.2), .tableOrShelf, in: try furnished)
        assertOn(hit, "bed", at: SIMD3(2.5, 0.5, 0.2))
    }

    func testARayThatMissesEveryDrawnTopLandsOnTheTopStraightUnderWhereItMeetsTheBox() throws {
        // Steep toward the headboard: in at the top of the box at z = -0.85 (between the pillows),
        // out at the back, over no drawn top. Straight under that point is the mattress.
        let hit = try landed(from: SIMD3(2.5, 1.5, 0), toward: SIMD3(2.5, 1.0, -0.85), .tableOrShelf, in: try furnished)
        assertOn(hit, "bed", at: SIMD3(2.5, 0.5, -0.85))
    }

    func testATurnedBedStillLandsOnItsMattress() throws {
        // Turned a quarter: the headboard is along x = 1.5 to 1.58.
        let geometry = room([try object("bed", at: SIMD3(2.5, 0.5, 0), size: SIMD3(1.6, 1.0, 2.0), turn: .pi / 2)])
        assertOn(try fromAbove(1.54, 0, in: geometry), "bed", at: SIMD3(1.54, 1.0, 0))
        assertOn(try fromAbove(3.0, 0.3, in: geometry), "bed", at: SIMD3(3.0, 0.5, 0.3))
    }

    func testWithNoSurfaceChosenATapOnTheBedAlsoLandsOnTheMattress() throws {
        assertOn(try fromAbove(2.5, 0.3, nil, in: try furnished), "bed", at: SIMD3(2.5, 0.5, 0.3))
        let angled = try landed(from: SIMD3(2.5, 2.5, 2.0), toward: SIMD3(2.5, 0.5, 0), nil, in: try furnished)
        assertOn(angled, "bed", at: SIMD3(2.5, 0.5, 0))
        // In through the front of the box, over the mattress: the mattress, not the air at the front.
        let low = try landed(from: SIMD3(2.5, 1.6, 2.5), toward: SIMD3(2.5, 0.5, 0.2), nil, in: try furnished)
        assertOn(low, "bed", at: SIMD3(2.5, 0.5, 0.2))
    }

    func testWithNoSurfaceChosenTheBackOfASofaSeenFromBehindStaysTheSideItIs() throws {
        let hit = try landed(from: SIMD3(-2.9, 0.8, -2.8), toward: SIMD3(-2.9, 0.6, -1.95), nil, in: try furnished)
        guard case .object("sofa", _, .side) = hit.target else { return XCTFail("\(hit.target)") }
        XCTAssertEqual(hit.position.z, -1.95, accuracy: 1e-3)
    }

    // MARK: A sofa, a chair, a table

    func testASofaLandsOnItsSeatAndItsBackOnTheBack() throws {
        assertOn(try fromAbove(-2.9, -1.3, in: try furnished), "sofa", at: SIMD3(-2.9, 0.425, -1.3))
        assertOn(try fromAbove(-2.9, -1.85, in: try furnished), "sofa", at: SIMD3(-2.9, 0.85, -1.85))
    }

    func testAChairLandsOnItsSeat() throws {
        assertOn(try fromAbove(0.05, -2.1, in: try furnished), "chair", at: SIMD3(0.05, 0.45, -2.1))
    }

    func testATableAndTheStorageTopAreUnchanged() throws {
        assertOn(try fromAbove(0.3, 0.2, in: try furnished), "table", at: SIMD3(0.3, 0.75, 0.2))
        assertOn(try fromAbove(-3.5, 2.5, in: try furnished), "storage", at: SIMD3(-3.5, 1.8, 2.5))
    }

    func testTheCornerOfARoundTableFallsBackToTheTopOfItsBox() throws {
        // The drawn top is a disc of radius 0.5; the corner of its box has nothing drawn under it.
        let round = try object("table", at: SIMD3(2.5, 0.375, 2.0), size: SIMD3(1.0, 0.75, 1.0), attributes: ["TableShapeType.circularElliptic"])
        let geometry = room([round])
        assertOn(try fromAbove(2.5, 2.0, in: geometry), "table", at: SIMD3(2.5, 0.75, 2.0))
        assertOn(try fromAbove(2.95, 2.45, in: geometry), "table", at: SIMD3(2.95, 0.75, 2.45))
    }

    // MARK: Dragging

    func testDraggingOverTheBedSlidesOverTheMattress() throws {
        let geometry = try furnished
        let bedID = try XCTUnwrap(geometry.objects.first { $0.category == "bed" }?.id)
        let surface = PlacementDrag.surface(chosen: nil, ghostOn: .object(category: "bed", id: bedID, face: .top))
        XCTAssertEqual(surface, .tableOrShelf)
        for z: Float in [0.8, 0.4, 0.0, -0.4] {
            let result = PlacementDrag.target(ray: (SIMD3(2.5, 2.5, 2.4), SIMD3(2.5, 0.5, z) - SIMD3(2.5, 2.5, 2.4)), surface: surface, geometry: geometry, isPlanView: false, wallHeight: nil)
            guard case .hit(let hit) = result else { return XCTFail("\(result)") }
            assertOn(hit, "bed", at: SIMD3(2.5, 0.5, z))
        }
    }

    // MARK: What stands under a sampler

    func testTheSurfaceUnderASamplerOnTheMattressIsTheBed() throws {
        let below = try XCTUnwrap(SamplerStand.surfaceBelow(SIMD3(2.5, 0.5, 0.3), geometry: try furnished))
        XCTAssertEqual(below.distance, 0, accuracy: 1e-3)
        XCTAssertEqual(below.point.y, 0.5, accuracy: 1e-3)
        guard case .object("bed", _, .top) = below.target else { return XCTFail("\(below.target)") }
    }

    func testAnApolloOnTheMattressGetsNoPoleAndOneAboveItAPoleToTheMattress() throws {
        let up = SIMD3<Float>(0, 1, 0)
        // The Apollo's intake is 67 mm above its base (the table case in SamplerStandTests).
        XCTAssertNil(SamplerStand.pole(intake: SIMD3(2.5, 0.567, 0.3), samplerType: "Apollo", surfaceNormal: up, geometry: try furnished))
        let pole = try XCTUnwrap(SamplerStand.pole(intake: SIMD3(2.5, 1.3, 0.3), samplerType: "Apollo", surfaceNormal: up, geometry: try furnished))
        XCTAssertEqual(pole.bottom.y, 0.5, accuracy: 1e-3)
    }

    func testTheSurfaceUnderASamplerOnTheTableIsUnchanged() throws {
        let below = try XCTUnwrap(SamplerStand.surfaceBelow(SIMD3(0.3, 0.75, 0.2), geometry: try furnished))
        XCTAssertEqual(below.distance, 0, accuracy: 1e-3)
        guard case .object("table", _, .top) = below.target else { return XCTFail("\(below.target)") }
    }

    // MARK: Fix round 1: built once per geometry

    private var everything: RoomGeometry {
        get throws {
            room([
                try bed, try sofa, try chair,
                try object("table", at: SIMD3(2.5, 0.375, 2.2), size: SIMD3(1.0, 0.75, 1.0), attributes: ["TableShapeType.circularElliptic"]),
                try object("storage", at: SIMD3(-2, 0.9, 2.7), size: SIMD3(0.9, 1.8, 0.35), turn: .pi, attributes: ["StorageType.shelf"]),
                try object("bed", at: SIMD3(-2.5, 0.5, 1.0), size: SIMD3(1.4, 1.0, 1.9), turn: .pi / 2),
            ])
        }
    }

    func testTheTopsBuiltOnceGiveTheSameAnswersAsTopsBuiltOnTheSpot() throws {
        let geometry = try everything
        let built = DrawnFurnitureTops(objects: geometry.objects, models: FurnitureDesigner.models(for: geometry.objects))
        let onTheSpot = DrawnFurnitureTops()
        let cameras: [SIMD3<Float>] = [SIMD3(0, 2.6, 0), SIMD3(3.5, 1.6, 2.8), SIMD3(-3.6, 1.2, -2.6), SIMD3(-1, 2.0, 0.5)]
        var compared = 0
        var onFurniture = 0
        for x in stride(from: Float(-3.9), through: 3.9, by: 0.3) {
            for z in stride(from: Float(-2.9), through: 2.9, by: 0.3) {
                let floorPoint = SIMD3<Float>(x, 0.3, z)
                var rays = [(SIMD3<Float>(x, 12, z), SIMD3<Float>(0, -1, 0))]
                rays += cameras.map { ($0, floorPoint - $0) }
                for (origin, direction) in rays {
                    for surface in [PlacementSurface?.none, .tableOrShelf] {
                        let cached = PlacementTargeting.target(origin: origin, direction: direction, surface: surface, geometry: geometry, isPlanView: false, tops: built)
                        let fresh = PlacementTargeting.target(origin: origin, direction: direction, surface: surface, geometry: geometry, isPlanView: false, tops: onTheSpot)
                        XCTAssertEqual(cached, fresh, "from \(origin) along \(direction), \(String(describing: surface))")
                        compared += 1
                        if case .hit(let hit) = cached, case .object = hit.target { onFurniture += 1 }
                    }
                }
                for y: Float in [0.3, 0.55, 0.9, 1.4] {
                    let point = SIMD3<Float>(x, y, z)
                    let cached = SamplerStand.surfaceBelow(point, geometry: geometry, tops: built)
                    let fresh = SamplerStand.surfaceBelow(point, geometry: geometry)
                    XCTAssertEqual(cached?.point, fresh?.point)
                    XCTAssertEqual(cached?.target, fresh?.target)
                }
            }
        }
        XCTAssertGreaterThan(onFurniture, compared / 10, "enough of the rays land on furniture to mean something")
    }

    func testAnObjectThatChangedSinceTheTopsWereBuiltIsReadAsItIsNow() throws {
        let old = try bed
        var taller = old
        taller.dimensions = CodableVector3(SIMD3(1.6, 1.4, 2.0))
        taller.transform = try SpatialTransform(translation: SIMD3(2.5, 0.7, 0))
        let built = DrawnFurnitureTops(objects: [old])
        let origin = SIMD3<Float>(2.5, 12, 0.3)
        XCTAssertEqual(built.firstTop(of: taller, origin: origin, direction: down), DrawnFurnitureTops().firstTop(of: taller, origin: origin, direction: down))
        XCTAssertEqual(try XCTUnwrap(built.firstTop(of: old, origin: origin, direction: down)).position.y, 0.5, accuracy: 1e-3)
    }

    // MARK: Fix round 1: the review notes, pinned

    func testTheTwoCentimeterStripBesideTheMattressIsTheFrameTopAsDrawn() throws {
        // The mattress is drawn 2 cm in from each side of the frame (review note 2: kept as drawn).
        assertOn(try fromAbove(1.71, 0.3, in: try furnished), "bed", at: SIMD3(1.71, 0.25, 0.3))
    }

    func testALowTapThroughTheOpenFrontOfAShelfLandsOnTheBoardItPointsAt() throws {
        // Review note 4: a shelf's inner board is a top too. Boards at 0.732 m and 1.088 m.
        let geometry = room([try object("storage", at: SIMD3(-2, 0.9, 2.7), size: SIMD3(0.9, 1.8, 0.35), turn: .pi, attributes: ["StorageType.shelf"])])
        let hit = try landed(from: SIMD3(-2, 1.0, 1.5), toward: SIMD3(-2, 0.732, 2.7), .tableOrShelf, in: geometry)
        assertOn(hit, "storage", at: SIMD3(-2, 0.732, 2.7))
        assertOn(try fromAbove(-2, 2.7, in: geometry), "storage", at: SIMD3(-2, 1.8, 2.7))
    }

    func testABedLeaningLessThanFortyFiveDegreesLandsOnItsLeaningMattress() throws {
        var matrix = simd_float4x4(simd_quatf(angle: .pi / 6, axis: SIMD3(0, 0, 1)))
        matrix.columns.3 = SIMD4(2.5, 0.5, 0, 1)
        let leaning = RoomObject(category: "bed", transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(SIMD3(1.6, 1.0, 2.0)))
        let hit = try fromAbove(2.5, 0.3, in: room([leaning]))
        XCTAssertEqual(hit.position.y, 0.5, accuracy: 1e-3)
        XCTAssertEqual(hit.normal.y, cos(Float.pi / 6), accuracy: 1e-4)
    }

    func testAnObjectLeaningMoreThanFortyFiveDegreesKeepsTheBoxAsBefore() throws {
        var matrix = simd_float4x4(simd_quatf(angle: .pi / 3, axis: SIMD3(0, 0, 1)))
        matrix.columns.3 = SIMD4(2.5, 1.0, 2.0, 1)
        let leaning = RoomObject(category: "storage", transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(SIMD3(0.5, 0.5, 0.5)))
        let geometry = room([leaning])
        let below = try XCTUnwrap(SamplerStand.surfaceBelow(SIMD3(2.5, 2.0, 2.0), geometry: geometry))
        guard case .object(_, let id, _) = below.target else { return XCTFail("\(below.target)") }
        XCTAssertEqual(id, leaning.id, "the old box test, as for any leaning object")
        XCTAssertEqual(below.point.y, try XCTUnwrap(RoomModelRaycaster.raycast(origin: SIMD3(2.5, 2.001, 2.0), direction: down, in: geometry)).position.y, accuracy: 1e-4)
        XCTAssertEqual(PlacementTargeting.target(origin: SIMD3(2.5, 12, 2.0), direction: down, surface: .tableOrShelf, geometry: geometry, isPlanView: true), .miss(.noTopThere))
    }

    func testATapFromUnderATableStillLandsOnItsTopAsBefore() throws {
        let hit = try landed(from: SIMD3(0.3, 0.2, 0.2), toward: SIMD3(0.3, 1, 0.2), .tableOrShelf, in: try furnished)
        assertOn(hit, "table", at: SIMD3(0.3, 0.75, 0.2))
    }
}
