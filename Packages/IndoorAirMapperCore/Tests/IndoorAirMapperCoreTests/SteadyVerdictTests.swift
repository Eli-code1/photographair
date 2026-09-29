import XCTest
import simd
@testable import IndoorAirMapperCore

/// One room scanned four times the same way gets the same kind four times.
///
/// The owner's room "Huddle", four scans in seven minutes: three were called suspect for one
/// wall direction (0.23, 0.23, 0.17 of its samples on its walls), the fourth was fine with the
/// same wall excused as cluttered (0.28). The other directions had 0.62 to 0.95, the floor
/// agreed within 3 cm. The excuse asked for a quarter of the wall's own samples, and that wall
/// read around a quarter. The numbers below are his, from the recorder. The samples are made
/// up: where his samples lay is not in the recorder.
final class SteadyVerdictTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let up = SIMD3<Float>(0, 1, 0)
    private let viewpoint = SIMD3<Float>(0.3, 1.3, -0.2)

    private func classroom() -> RoomGeometry {
        var geometry = DemoClassroom.make(now: now).geometry
        geometry.objects = []
        return geometry
    }

    private func inward(_ wall: RoomSurface) -> SIMD3<Float> {
        var normal = wall.worldNormal
        if simd_dot(normal, viewpoint - wall.transform.position) < 0 { normal = -normal }
        return normal
    }

    private func isEast(_ wall: RoomSurface) -> Bool { wall.transform.position.x > 1 }
    private func isWest(_ wall: RoomSurface) -> Bool { wall.transform.position.x < -1 }
    private func isNorth(_ wall: RoomSurface) -> Bool { wall.transform.position.z > 1 }

    /// What the samples of one wall are: how many, what share of 100 lies on the wall, and
    /// where the others lie, in meters in front of the wall (behind it when negative).
    private struct Wall {
        var count: Int
        var onWall: Int
        var offWallAt: Float
    }

    private func room(_ model: RoomGeometry, floorAt floorOffset: Float = 0, _ wall: (RoomSurface) -> Wall) -> [ScanAlignmentSample] {
        var samples: [ScanAlignmentSample] = []
        for surface in model.surfaces where surface.kind == .wall {
            let facing = inward(surface)
            let spec = wall(surface)
            for index in 0..<spec.count {
                let along = (Float(index % 25) + 0.5) / 25 - 0.5
                let world = surface.transform.simdMatrix * SIMD4<Float>(along * surface.dimensions.x * 0.9, Float(index / 25 % 4) * 0.2 - 0.3, 0, 1)
                let isOnWall = (index * 37) % 100 < spec.onWall
                let position = SIMD3<Float>(world.x, world.y, world.z) + facing * (isOnWall ? 0 : spec.offWallAt)
                samples.append(ScanAlignmentSample(position: position, normal: facing, source: .depth, viewpoint: viewpoint))
            }
        }
        for index in 0..<40 {
            let angle = Float(index) / 40 * 2 * .pi
            let position = SIMD3(cos(angle), (model.floorY ?? 0) + floorOffset, sin(angle))
            samples.append(ScanAlignmentSample(position: position, normal: up, source: .depth, viewpoint: viewpoint))
        }
        return samples
    }

    private func moved(_ samples: [ScanAlignmentSample], by shift: SIMD3<Float>) -> [ScanAlignmentSample] {
        samples.map { ScanAlignmentSample(position: $0.position + shift, normal: $0.normal, source: .depth, viewpoint: viewpoint) }
    }

    /// One scan of the Huddle by the numbers of the recorder: the weak direction (west here),
    /// the direction opposite (east), and the two others (north, south), each as samples and
    /// share. `weakAt` is where the samples of the weak wall lie that are not on it.
    private struct Scan {
        var name: String
        var weak: (count: Int, share: Int)
        var opposite: (count: Int, share: Int)
        var north: (count: Int, share: Int)
        var south: (count: Int, share: Int)
    }

    private let huddle = [
        Scan(name: "15:13:03", weak: (184, 23), opposite: (256, 45), north: (212, 95), south: (684, 62)),
        Scan(name: "15:13:54", weak: (114, 23), opposite: (52, 69), north: (365, 76), south: (164, 86)),
        Scan(name: "15:15:22", weak: (242, 17), opposite: (140, 66), north: (265, 94), south: (277, 77)),
        Scan(name: "15:16:39", weak: (123, 28), opposite: (89, 74), north: (562, 69), south: (102, 76)),
    ]

    private func samples(of scan: Scan, _ model: RoomGeometry, weakAt: Float, oppositeAt: Float = 0.35) -> [ScanAlignmentSample] {
        room(model) { wall in
            if self.isWest(wall) { return Wall(count: scan.weak.count, onWall: scan.weak.share, offWallAt: weakAt) }
            if self.isEast(wall) { return Wall(count: scan.opposite.count, onWall: scan.opposite.share, offWallAt: oppositeAt) }
            if self.isNorth(wall) { return Wall(count: scan.north.count, onWall: scan.north.share, offWallAt: 0.35) }
            return Wall(count: scan.south.count, onWall: scan.south.share, offWallAt: 0.35)
        }
    }

    // MARK: - The four scans of the Huddle

    func testTheFourScansOfTheHuddleHaveTheSameKindWhenTheWallIsReadBehindItsModel() {
        // On the room model of the last scan, the vent finder saw the surface of the door in
        // that wall 0.11 to 0.21 m behind the wall of the model. So: behind, at 0.13.
        let model = classroom()
        for scan in huddle {
            let result = ScanAlignmentCheck.evaluate(samples: samples(of: scan, model, weakAt: -0.13), geometry: model)
            XCTAssertEqual(result.verdict, .aligned, scan.name)
            XCTAssertEqual(result.findingKind, .small, scan.name)
            XCTAssertTrue(result.passes, scan.name)
            XCTAssertEqual(ScanFindings.today(of: result, wallsPass: true), [.clutteredWall], scan.name)
            XCTAssertEqual(ScanFindings.kindToday(of: result), .small, "read back from the numbers: \(scan.name)")
        }
    }

    func testTheFourScansOfTheHuddleHaveTheSameKindWhenThingsStandInFrontOfTheWall() {
        let model = classroom()
        for scan in huddle {
            let result = ScanAlignmentCheck.evaluate(samples: samples(of: scan, model, weakAt: 0.35), geometry: model)
            XCTAssertEqual(result.findingKind, .small, scan.name)
            XCTAssertTrue(result.passes, scan.name)
        }
    }

    func testTheSharesOfTheMadeUpScansAreHis() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: samples(of: huddle[2], model, weakAt: -0.13), geometry: model)
        let west = result.directions.min { ($0.share ?? 1) < ($1.share ?? 1) }
        XCTAssertEqual(west?.share ?? 0, 0.17, accuracy: 0.02)
        XCTAssertEqual(west?.sampleCount, 242)
    }

    // MARK: - Where the samples lie, in the file and in the recorder

    func testEveryDirectionSaysWhereItsSamplesThatDoNotAgreeLie() throws {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: samples(of: huddle[1], model, weakAt: -0.13), geometry: model)
        let west = try XCTUnwrap(result.directions.first { $0.isCluttered })
        XCTAssertTrue(west.sidesAreKnown)
        XCTAssertEqual(west.shareBehind ?? 0, 0.77, accuracy: 0.03)
        XCTAssertEqual(west.shareInFront ?? 1, 0, accuracy: 0.001)
        XCTAssertEqual(west.behindMedianMeters ?? 0, 0.13, accuracy: 0.01)
        XCTAssertNil(west.inFrontMedianMeters)
        let east = try XCTUnwrap(result.directions.first { abs(RoomModelPlanes.degreesBetween($0.facingDegrees, west.facingDegrees) - 180) < 5 })
        XCTAssertEqual(east.shareInFront ?? 0, 0.31, accuracy: 0.03)
        XCTAssertEqual(east.inFrontMedianMeters ?? 0, 0.35, accuracy: 0.01)
        XCTAssertEqual(east.shareBehind ?? 1, 0, accuracy: 0.001)
    }

    func testTheSidesGoIntoTheFileAndComeBack() throws {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: samples(of: huddle[1], model, weakAt: -0.13), geometry: model)
        let json = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertTrue(json.contains("\"behindCount\""))
        XCTAssertTrue(json.contains("\"behindMedianMeters\""))
        let read = try JSONDecoder().decode(ScanAlignmentResult.self, from: Data(json.utf8))
        XCTAssertEqual(read, result)
        XCTAssertEqual(ScanFindings.kindToday(of: read), .small, "the file reads as the check found it")
    }

    func testTheRecorderLineSaysWhereTheSamplesLie() {
        let direction = ScanAlignmentDirection(
            facingDegrees: 183, sampleCount: 114, agreeingCount: 26,
            inFrontCount: 10, behindCount: 78, inFrontMedianMeters: 0.412, behindMedianMeters: 0.131
        )
        XCTAssertEqual(direction.sidesLine, "front=0.09 frontMedian=0.412 behind=0.68 behindMedian=0.131")
        XCTAssertEqual(ScanAlignmentDirection(facingDegrees: 3, sampleCount: 52, agreeingCount: 36).sidesLine, "front=none behind=none")
    }

    // MARK: - What stays serious

    func testAShiftAlongOneAxisIsSeriousWhateverItsSize() {
        let model = classroom()
        let clean = room(model) { _ in Wall(count: 100, onWall: 95, offWallAt: 0.35) }
        for distance: Float in [0.13, 0.2, 0.35] {
            for shift in [SIMD3<Float>(distance, 0, 0), SIMD3(-distance, 0, 0), SIMD3(0, 0, distance), SIMD3(0, 0, -distance)] {
                let result = ScanAlignmentCheck.evaluate(samples: moved(clean, by: shift), geometry: model)
                XCTAssertEqual(result.findingKind, .serious, "\(shift)")
                XCTAssertFalse(result.passes, "\(shift)")
                XCTAssertTrue(result.clutteredDirections.isEmpty, "\(shift)")
            }
        }
    }

    func testTheHuddleShiftedAlongTheAxisOfItsWeakWallIsSerious() {
        // The picture of the Huddle made by a frame that is off: the weak wall and the wall
        // opposite both move off their walls, to the same side in the room.
        let model = classroom()
        for scan in huddle {
            for distance: Float in [0.2, 0.35] {
                for shift in [SIMD3<Float>(distance, 0, 0), SIMD3(-distance, 0, 0)] {
                    let result = ScanAlignmentCheck.evaluate(samples: moved(samples(of: scan, model, weakAt: 0.35), by: shift), geometry: model)
                    XCTAssertFalse(result.passes, "\(scan.name) \(shift)")
                }
            }
        }
    }

    func testTwoWallsThatDoNotFaceEachOtherAreSeriousEvenWhenTheirOppositesAreClean() {
        // Each of the two would be excused by the wall opposite to it, and together more than
        // half of the samples agree. Two axes that read badly is what a turned model does.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            Wall(count: 100, onWall: self.isWest(wall) || self.isNorth(wall) ? 30 : 95, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
        XCTAssertEqual(result.findingKind, .serious)
    }

    func testAWallThatReadsBadlyTogetherWithAFloorThatDoesNotMatchIsSerious() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: room(model, floorAt: -0.2) { wall in
            Wall(count: 100, onWall: self.isWest(wall) ? 29 : 90, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertEqual(result.verdict, .suspect)
        XCTAssertEqual(result.reason, .wallsDoNotMatch)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertEqual(ScanFindings.kindToday(of: result), .serious, "read back from the numbers")
    }

    func testTheWallAloneIsStillSmallWithAFloorThatMatches() {
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            Wall(count: 100, onWall: self.isWest(wall) ? 29 : 90, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertEqual(result.findingKind, .small)
    }

    func testAWallOppositeWithItsOwnSurfaceBehindItIsNotExcusing() {
        // Things in front of the east wall land on it after a shift, and its own surface lies
        // behind it. The west wall has 15 percent on it, less than a quarter.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            if self.isWest(wall) { return Wall(count: 100, onWall: 15, offWallAt: 0.35) }
            if self.isEast(wall) { return Wall(count: 100, onWall: 70, offWallAt: -0.35) }
            return Wall(count: 100, onWall: 95, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertFalse(result.passes)
        XCTAssertEqual(result.findingKind, .serious)
    }

    // MARK: - The line under "More"

    func testTheLineUnderMoreSaysWhatIsKnownAndIsCalm() {
        // The check does not know why a wall reads badly: things in front of it, slats, glass,
        // a recessed door. The line says so, and that nothing is to be done.
        XCTAssertEqual(
            ScanRules.clutteredWallNote,
            "One wall could not be read well. It may have glass, slats, or things in front of it. It does not change the result."
        )
        XCTAssertEqual(ScanRules.note(for: .clutteredWall), ScanRules.clutteredWallNote)
        let lowered = ScanRules.clutteredWallNote.lowercased()
        for banned in ["tracking", "frame", "coordinate", "\u{2014}", "\u{2013}", "scan again", "rescan"] {
            XCTAssertFalse(lowered.contains(banned), banned)
        }
        XCTAssertEqual(ScanFinding.clutteredWall.kind, .small)
    }

    // MARK: - Old files

    func testAnOlderFileWithoutSidesIsJudgedAsBefore() throws {
        // Written before the sides were kept: the quarter still decides.
        let json = Data(#"""
        {"agreeingCount":480,"anchorSampleCount":0,"depthSampleCount":1670,"directions":[
        {"agreeingCount":36,"facingDegrees":3,"sampleCount":52},
        {"agreeingCount":277,"facingDegrees":93,"sampleCount":365},
        {"agreeingCount":26,"facingDegrees":183,"sampleCount":114},
        {"agreeingCount":141,"facingDegrees":273,"sampleCount":164}],
        "facingNoWallCount":40,"floorOffsetMeters":0.03,"floorSampleCount":379,"floorWasJudged":true,
        "medianDistanceMeters":0.05,"reason":"wallsDoNotMatch","ruleVersion":2,"sampleCount":695,
        "verdict":"suspect","wallDirectionCount":2}
        """#.utf8)
        let stored = try JSONDecoder().decode(ScanAlignmentResult.self, from: json)
        XCTAssertFalse(stored.directions.contains { $0.sidesAreKnown })
        XCTAssertEqual(ScanFindings.kindToday(of: stored), .serious)
        XCTAssertFalse(ScanAlignmentCheck.directionsPass(stored.directions, by: .ofToday))
    }
}
