import XCTest
import simd
@testable import IndoorAirMapperCore

/// What stays serious since task 43, what the recorder writes, and old files.
///
/// The owner's room "Huddle" was called suspect three times and fine once for one wall that is
/// mostly a door (`WallOpeningTests`). What a frame that is off does must stay serious.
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

    // MARK: - The recorder

    func testTheRecorderLineSaysWhereTheSamplesLie() {
        let direction = ScanAlignmentDirection(
            facingDegrees: 183, sampleCount: 114, agreeingCount: 26,
            inFrontCount: 10, behindCount: 78, inFrontMedianMeters: 0.412, behindMedianMeters: 0.131, inOpeningCount: 140
        )
        XCTAssertEqual(direction.sidesLine, "front=0.09 frontMedian=0.412 behind=0.68 behindMedian=0.131 inOpening=140")
        XCTAssertEqual(
            ScanAlignmentDirection(facingDegrees: 3, sampleCount: 52, agreeingCount: 36).sidesLine,
            "front=none behind=none inOpening=none"
        )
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

    func testTwoWallsThatDoNotFaceEachOtherAreSmallWhenTheirOppositesAreClean() {
        // Changed with task 91. Before, this was serious: two axes that read badly was taken
        // for what a turned model does. But a turn moves every wall off, and here the walls
        // opposite the two that fail are clean (east and south, 95 percent), on two axes 90
        // degrees apart, and each wall that fails keeps 30 percent on it: furniture along two
        // walls of a corner. 4 of the 5 scans the iPad called serious in builds 91 to 96 looked
        // like this (`FurnishedRoomScanTests`).
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            Wall(count: 100, onWall: self.isWest(wall) || self.isNorth(wall) ? 30 : 95, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertEqual(result.verdict, .aligned)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertEqual(result.clutteredDirections.count, 2)
        XCTAssertTrue(result.passes)
    }

    func testTwoWallsOfTwoAxesThatFailAreSeriousInAPositionCheck() {
        // The position check keeps the rule of task 43: it compares with the scan.
        let model = classroom()
        let scan = ScanAlignmentCheck.evaluate(samples: room(model) { _ in Wall(count: 100, onWall: 95, offWallAt: 0.35) }, geometry: model)
        let later = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            Wall(count: 100, onWall: self.isWest(wall) || self.isNorth(wall) ? 30 : 95, offWallAt: 0.35)
        }, geometry: model, rule: .forThePositionCheck(after: scan))
        XCTAssertFalse(later.passes)
    }

    func testAWallWhoseOppositeWasNotSeenIsSmallWhenTwoOtherAxesAreClean() {
        // Task 91. The west wall fails with 30 percent on it, the east wall was not seen, and
        // the north and south walls are clean, but they lie on one axis. Rule B: fewer than two
        // axes have a clean wall, so it stays serious. With the east wall seen and clean it is
        // small.
        let model = classroom()
        let withoutEast = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            Wall(count: self.isEast(wall) ? 0 : 100, onWall: self.isWest(wall) ? 30 : 95, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertEqual(withoutEast.findingKind, .serious)
        let withEast = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            Wall(count: 100, onWall: self.isWest(wall) ? 30 : 95, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertEqual(withEast.findingKind, .small)
    }

    func testAnAxisWhoseBothWallsFailWithThingsInFrontOfBothIsSmall() {
        // Changed with task 125. Before, rule A of task 91 called this serious: both walls of
        // one axis fail, taken for the shift signature. But a shift along an axis puts the
        // surface of one of its two walls behind that wall, and here the misses of both walls
        // lie 0.35 m in front of them: furniture along two walls that face each other, as in
        // the owner's bedroom of 2026-11-27 (`FurnishedRoomScanTests`). Each wall keeps 40
        // percent on it and the other axis is clean.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            Wall(count: 100, onWall: self.isWest(wall) || self.isEast(wall) ? 40 : 95, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertEqual(result.findingKind, .small)
        XCTAssertTrue(result.passes)
        XCTAssertEqual(result.clutteredDirections.count, 2)
    }

    func testAnAxisWhoseBothWallsFailIsSeriousWhenOneHasItsSurfaceBehindIt() {
        // Task 91, rule A, as task 125 keeps it: the shift signature. The east wall's misses lie
        // behind it, where nothing real is but through glass or an opening.
        let model = classroom()
        let result = ScanAlignmentCheck.evaluate(samples: room(model) { wall in
            if self.isEast(wall) { return Wall(count: 100, onWall: 40, offWallAt: -0.35) }
            return Wall(count: 100, onWall: self.isWest(wall) ? 40 : 95, offWallAt: 0.35)
        }, geometry: model)
        XCTAssertEqual(result.findingKind, .serious)
        XCTAssertFalse(result.passes)
        XCTAssertTrue(result.clutteredDirections.isEmpty)
    }

    func testAnAxisWithThingsInFrontOfBothWallsIsSeriousOnceTheFrameIsShiftedAlongIt() {
        // Task 125: the room of the test above, its frame shifted. Whatever the size and the
        // way of the shift, one wall of the axis keeps nothing on it or has its surface behind it.
        let model = classroom()
        let cluttered = room(model) { wall in
            Wall(count: 100, onWall: self.isWest(wall) || self.isEast(wall) ? 40 : 95, offWallAt: 0.35)
        }
        for distance: Float in [0.13, 0.2, 0.35, 0.5] {
            for shift in [SIMD3<Float>(distance, 0, 0), SIMD3(-distance, 0, 0), SIMD3(0, 0, distance), SIMD3(0, 0, -distance)] {
                let result = ScanAlignmentCheck.evaluate(samples: moved(cluttered, by: shift), geometry: model)
                XCTAssertEqual(result.findingKind, .serious, "\(shift)")
                XCTAssertFalse(result.passes, "\(shift)")
            }
        }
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
            "One wall couldn't be read well (glass, slats, or things in front of it, probably). It doesn't change the result."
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
