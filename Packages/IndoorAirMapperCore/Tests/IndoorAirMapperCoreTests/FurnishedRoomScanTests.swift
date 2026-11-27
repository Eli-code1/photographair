import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 91: the check after the scan called ordinary furnished rooms serious.
///
/// The ten scans below are made-up rooms with the numbers of ten checks in the iPad's flight
/// recorder of builds 88 to 96 (the bug hunt of 2026-11-24): for every wall direction how many
/// samples it had, what share lay on its walls, what share lay in front of and behind them, and
/// how far in the median, and for the floor where its samples lay. Five were called serious and
/// five passed. Nothing else of the owner's rooms is in them: the walls stand on a circle of
/// 5 m, facing the ways the logged walls faced.
///
/// What the old rule (tasks 38 and 43) made of them, measured on this file before the change:
/// all five serious. What the rule of task 91 makes of them: build 91 01:46 stays serious (the
/// shift signature: both walls of one axis fail, one of them with 12 percent on it), the b96
/// room stays serious (only one axis has a clean wall: 79 has 296 of 610, 349 has 0.31 with
/// 69 percent of its samples 3.9 m in front of it), and the other three are small. The five that
/// passed still pass with nothing found.
final class FurnishedRoomScanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0, 1.3, 0)
    private let radius: Float = 5
    private let wallWidth: Float = 4

    /// One wall direction of a logged check.
    struct Side {
        var facing: Double
        var count: Int
        var onWall: Int
        var behind: Int
        var behindMeters: Float
        var frontMeters: Float

        /// From the shares of a recorder line, rounded as the line rounds them.
        init(_ facing: Double, _ count: Int, share: Double, front frontMeters: Float, behind: Double = 0, at behindMeters: Float = 1) {
            self.facing = facing
            self.count = count
            self.onWall = Int((share * Double(count)).rounded())
            self.behind = Int((behind * Double(count)).rounded())
            self.behindMeters = behindMeters
            self.frontMeters = frontMeters
        }

        /// From the counts of a file.
        init(_ facing: Double, _ count: Int, onWall: Int, front frontMeters: Float, behind: Int = 0, at behindMeters: Float = 1) {
            self.facing = facing
            self.count = count
            self.onWall = onWall
            self.behind = behind
            self.behindMeters = behindMeters
            self.frontMeters = frontMeters
        }
    }

    /// One logged check: its wall directions, walls of the room model that had no samples, and
    /// its samples that face up as (height over the floor of the room model, how many).
    struct Logged {
        var name: String
        var sides: [Side]
        var unseenWalls: [Double] = []
        var levels: [(from: Float, to: Float, count: Int)]
    }

    // MARK: - The made-up room

    private func normal(_ degrees: Double) -> SIMD3<Float> {
        let radians = Float(degrees * .pi / 180)
        return SIMD3(cos(radians), 0, sin(radians))
    }

    private func surface(_ kind: SurfaceKind, normal: SIMD3<Float>, along: SIMD3<Float>, at center: SIMD3<Float>, width: Float, height: Float) throws -> RoomSurface {
        let localY = simd_cross(normal, along)
        let matrix = simd_float4x4(SIMD4(along, 0), SIMD4(localY, 0), SIMD4(normal, 0), SIMD4(center, 1))
        return RoomSurface(kind: kind, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: height, z: 0))
    }

    /// Walls on a circle of 5 m, each facing into the room the way it is named, with a strip of
    /// floor in front of each wall (so every wall faces one way) and a floor in the middle.
    private func room(facing walls: [Double]) throws -> RoomGeometry {
        var surfaces: [RoomSurface] = []
        for degrees in walls {
            let inward = normal(degrees)
            let along = simd_cross(up, inward)
            let foot = -radius * inward
            surfaces.append(try surface(.wall, normal: inward, along: along, at: foot + SIMD3(0, 1.25, 0), width: wallWidth, height: 2.5))
            surfaces.append(try surface(.floor, normal: up, along: along, at: foot + inward * 0.5, width: wallWidth, height: 1))
        }
        surfaces.append(try surface(.floor, normal: up, along: SIMD3(1, 0, 0), at: .zero, width: 3, height: 3))
        return RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: now)
    }

    private func samples(of logged: Logged) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        for side in logged.sides {
            let inward = normal(side.facing)
            let along = simd_cross(up, inward)
            let foot = -radius * inward
            for index in 0..<side.count {
                let sideways = ((Float(index % 20) + 0.5) / 20 - 0.5) * wallWidth * 0.9
                let height = 0.65 + Float(index / 20 % 5) * 0.3
                let onWall = foot + along * sideways + SIMD3(0, height, 0)
                let offset: SIMD3<Float>
                if index < side.onWall {
                    offset = .zero
                } else if index < side.onWall + side.behind {
                    offset = -inward * side.behindMeters
                } else {
                    offset = inward * side.frontMeters
                }
                samples.append(ScanAlignmentSample(position: onWall + offset, normal: inward, source: .depth, viewpoint: viewpoint))
            }
        }
        for level in logged.levels {
            for index in 0..<level.count {
                let step = level.count > 1 ? (level.to - level.from) / Float(level.count - 1) : 0
                let angle = Float(index) * 2.4
                let position = SIMD3(cos(angle) * 1.2, level.from + step * Float(index), sin(angle) * 1.2)
                samples.append(ScanAlignmentSample(position: position, normal: up, source: .depth, viewpoint: viewpoint))
            }
        }
        return samples
    }

    private func check(_ logged: Logged) throws -> ScanAlignmentResult {
        let model = try room(facing: logged.sides.map(\.facing) + logged.unseenWalls)
        return ScanAlignmentCheck.evaluate(samples: samples(of: logged), geometry: model)
    }

    // MARK: - The five that were called serious

    /// Build 91, 2026-11-23 01:46:09, 113 s: two opposite walls off in opposite directions.
    private let build91Shift = Logged(name: "build 91 01:46", sides: [
        Side(34, 737, share: 0.35, front: 1.346, behind: 0.06, at: 0.151),
        Side(124, 517, share: 0.12, front: 1.487, behind: 0.03, at: 1.818),
        Side(214, 712, share: 0.79, front: 0.228),
        Side(304, 455, share: 0.31, front: 0.333, behind: 0.46, at: 1.277),
    ], levels: [(-0.037, 0.062, 133), (0.15, 0.19, 115), (0.25, 0.29, 38)])

    /// Build 91, 2026-11-23 01:47:26, 51 s: furniture along two walls of a corner.
    private let build91Corner = Logged(name: "build 91 01:47", sides: [
        Side(56, 362, share: 0.45, front: 1.687, behind: 0.02, at: 1.717),
        Side(146, 309, share: 0.55, front: 2.337),
        Side(236, 317, share: 0.83, front: 1.727, behind: 0.07, at: 0.355),
        Side(326, 228, share: 0.36, front: 0.557, behind: 0.04, at: 0.937),
    ], levels: [(-0.024, 0.074, 178), (0.35, 0.39, 7), (0.45, 0.49, 9)])

    /// The developer copy, 2026-11-24 17:36:03: steps going down 0.42 m, one wall with things in
    /// front of it. Its floor was taken from the steps.
    private let stepsDown = Logged(name: "developer 17:36", sides: [
        Side(3, 234, share: 0.52, front: 1.678, behind: 0.21, at: 1.072),
        Side(93, 677, share: 0.86, front: 0.144, behind: 0.05, at: 1.242),
        Side(183, 260, share: 0.30, front: 1.895, behind: 0.11, at: 0.687),
        Side(273, 466, share: 0.90, front: 0.205, behind: 0.01, at: 0.892),
    ], levels: [(-0.509, -0.410, 43), (-0.17, -0.12, 38), (-0.04, 0.045, 352), (0.42, 0.48, 19), (0.92, 0.98, 21), (1.12, 1.18, 23)])

    /// The developer copy, 2026-11-25 01:27:58 (Continue Anyway was tapped): one wall seen
    /// through glass or an opening, its opposite never seen, and one wall with something 3.9 m
    /// in front of it.
    private let glassAndFarFront = Logged(name: "developer 01:27", sides: [
        Side(79, 610, onWall: 296, front: 0.933, behind: 294, at: 1.887),
        Side(169, 214, onWall: 187, front: 0.200),
        Side(349, 162, onWall: 50, front: 3.911),
    ], unseenWalls: [259], levels: [(-0.003, 0.076, 119), (0.62, 0.68, 15), (0.72, 0.78, 21), (0.82, 0.88, 10)])

    /// The developer copy, 2026-11-25 01:44:39, a bedroom: two short angled walls whose
    /// opposites were never seen; the bed was the fullest level.
    private let bedroom = Logged(name: "developer 01:44", sides: [
        Side(69, 98, onWall: 56, front: 0.182, behind: 10, at: 0.250),
        Side(114, 53, onWall: 20, front: 0.137, behind: 8, at: 0.107),
        Side(204, 20, onWall: 8, front: 0.294),
        Side(249, 73, onWall: 56, front: 0.501),
        Side(339, 58, onWall: 39, front: 0.690),
    ], levels: [(-0.06, -0.04, 6), (0.01, 0.03, 8), (0.22, 0.28, 13), (0.33, 0.36, 2), (0.462, 0.528, 40), (0.62, 0.68, 7), (0.95, 1.05, 5)])

    // MARK: - The five that passed

    private let passed: [Logged] = [
        Logged(name: "2026-11-19 01:41", sides: [
            Side(55, 272, share: 0.81, front: 0.195), Side(145, 448, share: 0.75, front: 0.146),
            Side(235, 255, share: 0.90, front: 1.275, behind: 0.02, at: 1.039), Side(325, 272, share: 0.76, front: 0.217, behind: 0.01, at: 1.120),
        ], levels: [(-0.021, 0.071, 441), (0.72, 0.78, 110), (0.82, 0.88, 57)]),
        Logged(name: "2026-11-24 17:34", sides: [
            Side(69, 264, share: 0.93, front: 0.293, behind: 0.02, at: 1.486), Side(159, 254, share: 0.87, front: 0.120, behind: 0.05, at: 0.111),
            Side(249, 266, share: 0.80, front: 0.260, behind: 0.03, at: 1.475), Side(339, 103, share: 0.53, front: 1.799, behind: 0.04, at: 1.746),
        ], levels: [(-0.015, 0.083, 219), (0.72, 0.78, 79), (0.82, 0.88, 37)]),
        Logged(name: "2026-11-20 03:43", sides: [
            Side(83, 233, share: 0.83, front: 0.227, behind: 0.06, at: 0.296), Side(174, 153, share: 0.85, front: 0.789, behind: 0.02, at: 1.470),
            Side(264, 140, share: 0.82, front: 1.213), Side(354, 296, share: 0.74, front: 0.366, behind: 0.04, at: 1.426),
        ], levels: [(-0.029, 0.068, 456), (0.72, 0.78, 150)]),
        Logged(name: "2026-11-25 03:26", sides: [
            Side(89, 308, onWall: 287, front: 0.991), Side(179, 144, onWall: 111, front: 0.319),
            Side(269, 146, onWall: 86, front: 1.023, behind: 12, at: 1.188), Side(359, 247, onWall: 228, front: 0.281, behind: 1, at: 0.950),
        ], levels: [(-0.016, 0.066, 383), (0.72, 0.78, 161), (0.82, 0.88, 78)]),
        Logged(name: "2026-11-24 16:25", sides: [
            Side(41, 333, share: 0.88, front: 0.255), Side(131, 248, share: 0.83, front: 0.412, behind: 0.11, at: 0.546),
            Side(221, 645, share: 0.92, front: 0.127), Side(311, 127, share: 0.91, front: 0.659, behind: 0.04, at: 0.643),
        ], levels: [(-0.035, 0.065, 542), (0.42, 0.48, 23)]),
    ]

    // MARK: - Task 125: the scans of builds 98 to 101

    /// 2026-11-25 21:07:36, 111 s: every wall on its walls.
    private let build98Clean = Logged(name: "2026-11-25 21:07", sides: [
        Side(8, 543, onWall: 451, front: 0.558, behind: 34, at: 2.382),
        Side(98, 758, onWall: 666, front: 0.121, behind: 8, at: 1.046),
        Side(188, 618, onWall: 587, front: 0.134),
        Side(278, 555, onWall: 516, front: 0.228, behind: 13, at: 1.759),
    ], levels: [(-0.034, 0.060, 565), (0.72, 0.78, 19), (0.82, 0.88, 61)])

    /// 2026-11-26 21:37:56, 53 s: one wall with things 0.14 m in front of it.
    private let build100OneWall = Logged(name: "2026-11-26 21:37", sides: [
        Side(78, 237, onWall: 209, front: 1.623, behind: 3, at: 1.918),
        Side(168, 264, onWall: 173, front: 0.164, behind: 5, at: 0.159),
        Side(258, 190, onWall: 134, front: 0.164, behind: 28, at: 1.524),
        Side(348, 184, onWall: 74, front: 0.144, behind: 7, at: 1.907),
    ], levels: [(-0.028, 0.068, 415), (0.72, 0.78, 69), (0.82, 0.88, 32)])

    /// 2026-11-27 20:08:11, 53 s, the room "Tester": one wall with things 0.13 m in front of it.
    private let build101Tester = Logged(name: "2026-11-27 20:08", sides: [
        Side(66, 110, onWall: 105, front: 0.776),
        Side(156, 297, onWall: 259, front: 0.786, behind: 7, at: 0.838),
        Side(246, 250, onWall: 218, front: 1.715, behind: 2, at: 1.605),
        Side(336, 290, onWall: 82, front: 0.132, behind: 22, at: 1.901),
    ], levels: [(-0.007, 0.083, 347), (0.72, 0.78, 65), (0.82, 0.88, 63)])

    /// 2026-11-27 20:10:59, 80 s, the room "Beide", called serious by build 101: a bed with
    /// pillows and two small cabinets along the wall that faces 3 degrees, a desk and a sofa
    /// along the walls that face 183. Both walls of that axis fail, each with its misses in
    /// front of it (0.36 and 0.43 m in the median, inside the boxes of that furniture in the
    /// room model) and about a tenth of them behind.
    private let build101Beide = Logged(name: "2026-11-27 20:10", sides: [
        Side(3, 240, onWall: 74, front: 0.364, behind: 15, at: 2.037),
        Side(93, 202, onWall: 112, front: 0.176, behind: 24, at: 0.213),
        Side(183, 534, onWall: 258, front: 0.433, behind: 30, at: 0.457),
        Side(273, 244, onWall: 210, front: 0.199, behind: 1, at: 0.1003),
    ], levels: [(-0.027, 0.073, 428), (0.62, 0.68, 87), (0.72, 0.78, 19)])

    // MARK: - The rooms read as the recorder read them

    func testTheMadeUpRoomsHaveTheLoggedNumbers() throws {
        for logged in [build91Shift, build91Corner, stepsDown, glassAndFarFront, bedroom] + passed + task125 {
            let result = try check(logged)
            XCTAssertEqual(result.directions.count, logged.sides.count, logged.name)
            for side in logged.sides {
                guard let direction = result.directions.first(where: { RoomModelPlanes.degreesBetween($0.facingDegrees, side.facing) < 1 }) else {
                    XCTFail("\(logged.name) \(side.facing) not judged")
                    continue
                }
                XCTAssertEqual(direction.sampleCount, side.count, "\(logged.name) \(side.facing)")
                XCTAssertEqual(direction.agreeingCount, side.onWall, "\(logged.name) \(side.facing)")
                XCTAssertEqual(direction.behindCount, side.behind, "\(logged.name) \(side.facing)")
                XCTAssertEqual(direction.inFrontCount, side.count - side.onWall - side.behind, "\(logged.name) \(side.facing)")
            }
        }
    }

    // MARK: - What the rule of task 91 makes of them

    func testTheShiftOfBuild91StaysSerious() throws {
        let result = try check(build91Shift)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertFalse(result.passes)
        XCTAssertTrue(result.clutteredDirections.isEmpty)
    }

    func testTheCornerWithFurnitureAlongTwoWallsIsSmall() throws {
        let result = try check(build91Corner)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertTrue(result.passes)
        XCTAssertEqual(result.clutteredDirections.map { Int($0.facingDegrees.rounded()) }.sorted(), [56, 326])
    }

    func testTheRoomWithStepsGoingDownIsSmallAndItsFloorIsTheRealFloor() throws {
        let result = try check(stepsDown)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertTrue(result.passes)
        XCTAssertEqual(result.clutteredDirections.map { Int($0.facingDegrees.rounded()) }, [183])
        XCTAssertTrue(result.floorWasJudged)
        XCTAssertEqual(result.floorFoundMeters ?? -1, 0, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(result.underFloorSampleCount, 43)
    }

    func testTheRoomWithOneAxisHeldOnlyByAFailingWallStaysSerious() throws {
        // Rule B: wall 79 has 296 of 610 on it, under one half, and its opposite was never
        // seen, so only the axis of 169 and 349 has a clean wall. The controller's ruling on
        // 2026-11-24: keep it serious (349 has 69 percent of its samples 3.9 m in front of it).
        let result = try check(glassAndFarFront)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertFalse(result.passes)
    }

    func testTheBedroomWithTwoShortAngledWallsIsSmall() throws {
        let result = try check(bedroom)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertTrue(result.passes)
        XCTAssertEqual(result.clutteredDirections.map { Int($0.facingDegrees.rounded()) }.sorted(), [114, 204])
        XCTAssertFalse(result.floorWasJudged, "the bed is no floor")
    }

    func testTheFiveThatPassedStillPassWithNothingFound() throws {
        for logged in passed {
            let result = try check(logged)
            XCTAssertEqual(result.verdict, .aligned, logged.name)
            XCTAssertNil(result.findingKind, logged.name)
            XCTAssertTrue(result.clutteredDirections.isEmpty, logged.name)
            XCTAssertTrue(result.floorWasJudged, logged.name)
            XCTAssertLessThanOrEqual(result.floorOffsetMeters ?? 1, ScanAlignmentConstants.floorToleranceMeters, logged.name)
        }
    }

    // MARK: - What the rule of task 125 makes of them

    private var task125: [Logged] { [build98Clean, build100OneWall, build101Tester, build101Beide] }

    func testTheBedroomWithFurnitureAlongBothWallsOfOneAxisIsSmall() throws {
        // Build 101 called it serious by rule A (both walls of the axis 3 and 183 fail) and by
        // rule B (only the axis 93 and 273 has a clean wall). A shift along that axis would put
        // the surface of one of the two walls behind it, and the misses of both lie in front.
        let result = try check(build101Beide)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertTrue(result.passes)
        XCTAssertEqual(result.clutteredDirections.map { Int($0.facingDegrees.rounded()) }.sorted(), [3, 183])
    }

    func testTheBedroomsLineUnderMoreSaysTwoSides() throws {
        let result = try check(build101Beide)
        let notices = ScanCompletionNotices.of(
            choiceError: nil, verdict: result.verdict, notChecked: nil, result: result, positionIsConfirmed: true, warnings: []
        )
        XCTAssertNil(notices.headline)
        XCTAssertEqual(notices.more.map(\.text), [ScanRules.clutteredWallsNote(count: 2)])
        XCTAssertEqual(
            ScanRules.clutteredWallsNote(count: 2),
            "Walls on two sides couldn't be read well (glass, slats, or things in front of them, probably). It doesn't change the result."
        )
        XCTAssertEqual(ScanRules.clutteredWallsNote(count: 1), ScanRules.clutteredWallNote)
        let tester = try check(build101Tester)
        XCTAssertEqual(ScanRules.note(for: .clutteredWall, of: tester), ScanRules.clutteredWallNote)
    }

    func testTheOtherScansOfBuilds98To101ReadAsBefore() throws {
        let clean = try check(build98Clean)
        XCTAssertEqual(clean.verdict, .aligned)
        XCTAssertNil(clean.findingKind)
        for (logged, wall) in [(build100OneWall, 348), (build101Tester, 336)] {
            let result = try check(logged)
            XCTAssertEqual(result.findingKind, .small, logged.name)
            XCTAssertEqual(result.clutteredDirections.map { Int($0.facingDegrees.rounded()) }, [wall], logged.name)
        }
    }

    func testTheFileOfTheBedroomThatBuild101WroteStaysAsItWas() throws {
        // Review 2 of task 125: a stored file keeps no samples, so the axis excuse is given to a
        // file only where the check that wrote it said so. Build 101's file has no such mark.
        var stored = try storedByBuild96(build101Beide)
        stored.directions = stored.directions.map { direction in
            var old = direction
            old.turnDegrees = nil
            old.excusedWithTheWallOpposite = nil
            return old
        }
        XCTAssertEqual(ScanFindings.kindToday(of: stored), .serious)
        XCTAssertFalse(ScanFindings.passesToday(stored))
        XCTAssertFalse(ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: stored).allowsPlacement)
    }

    func testAFreshScanOfTheBedroomIsSmallAndReadsSmallFromItsFile() throws {
        let fresh = try check(build101Beide)
        XCTAssertEqual(fresh.findingKind, .small)
        XCTAssertEqual(fresh.directions.filter { $0.excusedWithTheWallOpposite == true }.map { Int($0.facingDegrees.rounded()) }.sorted(), [3, 183])
        let document = ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: fresh)
        let read = try JSONDecoder().decode(ScanAlignmentDocument.self, from: JSONEncoder().encode(document))
        XCTAssertEqual(ScanFindings.kindToday(of: read.result), .small)
        XCTAssertTrue(read.allowsPlacement)
    }

    // MARK: - Files that build 96 wrote

    /// The result as build 96 stored it: serious, nothing marked cluttered.
    private func storedByBuild96(_ logged: Logged) throws -> ScanAlignmentResult {
        var stored = try check(logged)
        stored.verdict = .suspect
        stored.reason = .wallsDoNotMatch
        stored.findingKind = .serious
        stored.directions = stored.directions.map { direction in
            var old = direction
            old.isCluttered = false
            return old
        }
        return stored
    }

    func testFilesThatBuild96CalledSeriousAreJudgedAgainFromTheirShares() throws {
        XCTAssertEqual(ScanFindings.kindToday(of: try storedByBuild96(build91Shift)), .serious)
        XCTAssertEqual(ScanFindings.kindToday(of: try storedByBuild96(glassAndFarFront)), .serious)
        XCTAssertEqual(ScanFindings.kindToday(of: try storedByBuild96(build91Corner)), .small)
        XCTAssertEqual(ScanFindings.kindToday(of: try storedByBuild96(bedroom)), .small)
        XCTAssertTrue(ScanFindings.today(of: try storedByBuild96(bedroom)).contains(.clutteredWall))

        // The steps room as stored: the floor taken from the steps, 0.423 m under the floor of
        // the room model, with 352 samples at the floor of the room model.
        var steps = try storedByBuild96(stepsDown)
        steps.floorFoundMeters = -0.423
        steps.floorOffsetMeters = 0.423
        steps.floorSampleCount = 43
        steps.underFloorSampleCount = 0
        steps.samplesAtModelFloorCount = 352
        XCTAssertEqual(ScanFindings.kindToday(of: steps), .small)
        XCTAssertTrue(ScanFindings.passesToday(steps))
        XCTAssertTrue(ScanAlignmentDocument(roomID: UUID(), checkedAt: now, result: steps).allowsPlacement)
    }
}
