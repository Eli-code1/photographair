import XCTest
import simd
@testable import IndoorAirMapperCore

/// The lines the camera-only scan draws over the camera (`CameraOnlyLiveEdgePlan`). Made-up rooms only.
final class CameraOnlyLiveEdgePlanTests: XCTestCase {
    typealias V = SIMD2<Double>
    typealias Plan = CameraOnlyLiveEdgePlan
    let square: [(V, V)] = [(V(0, 0), V(4, 0)), (V(4, 0), V(4, 4)), (V(4, 4), V(0, 4)), (V(0, 4), V(0, 0))]

    private func plan(_ live: [(V, V)], _ traced: [(V, V, Bool, Bool)], _ corners: [V] = [],
                      tracedFloor: Double = 0.02, tracedTop: Double = 2.38) -> [Plan.Line] {
        var memory = Plan.Memory()
        return Plan.plan(live: live, floor: 0, top: 2.4, traced: traced, corners: corners,
                         tracedFloor: tracedFloor, tracedTop: tracedTop, memory: &memory).lines
    }
    private func flat(_ l: Plan.Line) -> Bool { simd_distance(V(l.a.x, l.a.y), V(l.b.x, l.b.y)) >= 1e-6 }
    private func verticals(_ L: [Plan.Line]) -> [Plan.Line] { L.filter { !flat($0) } }
    private func horizontals(_ L: [Plan.Line]) -> [Plan.Line] { L.filter(flat) }
    private func length(_ L: [Plan.Line]) -> Double { L.map { simd_distance(V($0.a.x, $0.a.y), V($0.b.x, $0.b.y)) }.reduce(0, +) }
    private func along(_ L: [Plan.Line], y: Double, tol: Double = 0.1) -> [Plan.Line] {
        horizontals(L).filter { abs($0.a.y - y) < tol && abs($0.b.y - y) < tol }
    }
    private func doubled(_ V2: [Plan.Line]) -> Bool {
        for i in V2.indices { for j in V2.indices where j > i && simd_distance(V(V2[i].a.x, V2[i].a.y), V(V2[j].a.x, V2[j].a.y)) < 0.15 { return true } }
        return false
    }
    /// Ends of the horizontal lines at one height that no other line there shares.
    private func looseEnds(_ L: [Plan.Line], z: Double) -> Int {
        let level = horizontals(L).filter { abs($0.a.z - z) < 1e-9 }
        let ends = level.flatMap { [$0.a, $0.b] }
        return ends.filter { e in ends.filter { simd_distance($0, e) < 1e-6 }.count < 2 }.count
    }

    // MARK: - what is drawn

    func testLiveWallsAloneDrawTwelveLinesWithFourCorners() {
        let L = plan(square, [])
        XCTAssertEqual(L.count, 12)
        XCTAssertEqual(verticals(L).count, 4)
    }

    /// Codex, 2026-12-15: the first traced wall used to hide every live wall, so 12 lines fell to 2.
    func testOneTracedWallKeepsTheOtherWalls() {
        let L = plan(square, [(V(0.05, 0.02), V(3.95, 0.03), true, false)])
        XCTAssertEqual(L.count, 12)
        XCTAssertEqual(along(L, y: 0).count, 2, "the traced wall's two edges, no doubled live edge")
        XCTAssertEqual(verticals(L).count, 4)
        XCTAssertFalse(doubled(verticals(L)))
        XCTAssertEqual(L.filter { !$0.seen }.count, 1, "only the unseen foot is dashed")
    }

    func testTracedMiddleOfAWallKeepsTheLiveWallOnBothSidesWithNoCornerAtTheCuts() {
        let L = plan([(V(0, 0), V(4, 0))], [(V(1.5, 0.05), V(2.5, 0.05), true, true)])
        XCTAssertEqual(length(horizontals(L).filter { abs($0.a.z) < 1e-9 }), 4, accuracy: 1e-9)
        XCTAssertEqual(verticals(L).count, 2)
        XCTAssertTrue(verticals(L).allSatisfy { $0.a.x < 0.01 || $0.a.x > 3.99 })
    }

    func testATracedCornerReplacesTheLiveCornerBesideIt() {
        let L = plan(square, [(V(0.05, 0.02), V(3.95, 0.03), true, true)], [V(0.06, 0.04)])
        XCTAssertEqual(verticals(L).count, 4)
        XCTAssertFalse(doubled(verticals(L)))
        // Codex, 2026-12-16: it stands where the drawn walls meet (they were drawn on the live wall), not 6 cm off them.
        XCTAssertTrue(verticals(L).contains { simd_distance(V($0.a.x, $0.a.y), V(0, 0)) < 1e-9 })
        XCTAssertTrue(verticals(L).allSatisfy(joined(L)))
    }

    // MARK: - Codex, 2026-12-16: traced corners and overlapping traces

    let square3: [(V, V)] = [(V(0, 0), V(3, 0)), (V(3, 0), V(3, 3)), (V(3, 3), V(0, 3)), (V(0, 3), V(0, 0))]

    /// A vertical whose foot and top are both ends of the drawn edges at those heights.
    private func joined(_ L: [Plan.Line]) -> (Plan.Line) -> Bool {
        { v in
            let ends = self.horizontals(L).flatMap { [$0.a, $0.b] }
            return ends.contains { simd_distance($0, v.a) < 1e-6 } && ends.contains { simd_distance($0, v.b) < 1e-6 }
        }
    }

    /// Two traced walls meeting at a traced corner 5 cm inside the live one: the roof is drawn on the live walls, so
    /// the corner's vertical stood 7 cm from where the roof meets, joined to nothing.
    func testATracedCornerStandsWhereItsDrawnWallsMeet() {
        let L = plan(square3, [(V(0.05, 0.05), V(3, 0.05), true, true), (V(0.05, 0.05), V(0.05, 3), true, true)], [V(0.05, 0.05)],
                     tracedFloor: 0.05, tracedTop: 2.5)
        XCTAssertEqual(verticals(L).count, 4)
        XCTAssertFalse(doubled(verticals(L)))
        XCTAssertTrue(verticals(L).allSatisfy(joined(L)), "every vertical meets the foot and the roof")
        XCTAssertTrue(verticals(L).contains { simd_distance(V($0.a.x, $0.a.y), V(0, 0)) < 1e-9 })
        XCTAssertEqual(looseEnds(L, z: 0), 0)
        XCTAssertEqual(looseEnds(L, z: 2.4), 0)
    }

    /// A traced corner away from any drawn end goes onto the drawn wall it stands by, not beside it.
    func testATracedCornerInTheMiddleOfAWallStandsOnIt() {
        let L = plan([(V(0, 0), V(3, 0))], [(V(1, 0.05), V(2, 0.05), true, true)], [V(1.5, 0.08)])
        XCTAssertTrue(verticals(L).contains { abs($0.a.x - 1.5) < 1e-9 && abs($0.a.y) < 1e-9 })
    }

    /// Two traces overlapping along one wall, both seen: 13 m of roof with two loose ends. The wall is drawn once.
    func testOverlappingTracesDrawTheWallOnce() {
        let L = plan(square3, [(V(0, 0), V(2, 0), true, true), (V(1, 0), V(3, 0), true, true)], tracedFloor: 0.05, tracedTop: 2.5)
        for z in [0.0, 2.4] {
            XCTAssertEqual(length(horizontals(L).filter { abs($0.a.z - z) < 1e-9 }), 12, accuracy: 1e-9)
            XCTAssertEqual(looseEnds(L, z: z), 0)
        }
        XCTAssertEqual(verticals(L).count, 4)
    }

    /// Where overlapping traces saw different edges, each stretch keeps what was seen over it: seen by either is seen.
    func testOverlappingTracesKeepWhatEachSaw() {
        let L = plan(square3, [(V(0, 0), V(2, 0), true, false), (V(1, 0), V(3, 0), false, true)])
        let top = along(L, y: 0).filter { abs($0.a.z - 2.4) < 1e-9 }
        let foot = along(L, y: 0).filter { abs($0.a.z) < 1e-9 }
        XCTAssertEqual(length(top.filter(\.seen)), 2, accuracy: 1e-9)
        XCTAssertEqual(length(top.filter { !$0.seen }), 1, accuracy: 1e-9)
        XCTAssertEqual(length(foot.filter(\.seen)), 2, accuracy: 1e-9)
        XCTAssertEqual(length(foot.filter { !$0.seen }), 1, accuracy: 1e-9)
        XCTAssertEqual(looseEnds(L, z: 0), 0)
        XCTAssertEqual(looseEnds(L, z: 2.4), 0)
    }

    /// A real gap between two traces stays the live wall's own piece, not a traced stretch.
    func testARealGapBetweenTracesStaysLive() {
        let L = plan([(V(0, 0), V(3, 0))], [(V(0, 0), V(1, 0), false, false), (V(2, 0), V(3, 0), false, false)])
        let top = along(L, y: 0).filter { abs($0.a.z - 2.4) < 1e-9 }
        XCTAssertEqual(length(top), 3, accuracy: 1e-9)
        XCTAssertEqual(length(top.filter(\.seen)), 1, accuracy: 1e-9, "only the live piece in the gap is solid")
    }

    func testACrossingOrDistantTracedWallLeavesTheLiveWallWhole() {
        for traced in [(V(2, 0.1), V(2, 3), true, true), (V(0, 1), V(4, 1), true, true)] {
            let L = plan([(V(0, 0), V(4, 0))], [traced])
            XCTAssertEqual(length(horizontals(L).filter { abs($0.a.z) < 1e-9 && abs($0.a.y) < 1e-9 && abs($0.b.y) < 1e-9 }), 4, accuracy: 1e-9)
        }
    }

    /// Codex, 2026-12-15: a 5 cm margin left gaps beside an exact match (2.90 of 3 m drawn); either way round.
    func testAnExactMatchMeetsTheLiveWallWithNoGapEitherWayRound() {
        for (ta, tb) in [(V(1, 0), V(2, 0)), (V(2, 0), V(1, 0))] {
            let L = plan([(V(0, 0), V(3, 0))], [(ta, tb, true, true)])
            for z in [0.0, 2.4] {
                let level = horizontals(L).filter { abs($0.a.z - z) < 1e-9 }
                XCTAssertEqual(length(level), 3, accuracy: 1e-9)
                XCTAssertEqual(looseEnds(L, z: z), 2, "only the wall's two real ends")
            }
        }
    }

    /// Codex review of 7e632591: a traced middle metre 5 cm off the live wall, with a ceiling 10 cm off, left four
    /// loose top ends. The matched stretch is drawn on the live wall at its heights, so the edge runs unbroken.
    func testAShiftedTracedStretchJoinsTheLiveWallAtItsHeights() {
        let room: [(V, V)] = [(V(0, 0), V(3, 0)), (V(3, 0), V(3, 3)), (V(3, 3), V(0, 3)), (V(0, 3), V(0, 0))]
        for (ta, tb) in [(V(1, 0.05), V(2, 0.05)), (V(2, 0.05), V(1, 0.05))] {
            let L = plan(room, [(ta, tb, true, true)], tracedFloor: 0.1, tracedTop: 2.5)
            XCTAssertEqual(looseEnds(L, z: 2.4), 0, "the top is one closed loop")
            XCTAssertEqual(looseEnds(L, z: 0), 0, "and the foot")
            XCTAssertTrue(horizontals(L).allSatisfy { abs($0.a.z) < 1e-9 || abs($0.a.z - 2.4) < 1e-9 })
            XCTAssertEqual(verticals(L).count, 4)
        }
    }

    /// A short leftover beside a traced stretch joins it, so the edge reaches the corner.
    func testAShortLeftoverJoinsTheTracedStretch() {
        let L = plan(square, [(V(0.05, 0.02), V(3.95, 0.03), true, true)])
        XCTAssertEqual(length(along(L, y: 0).filter { abs($0.a.z) < 1e-9 }), 4, accuracy: 1e-9)
        XCTAssertEqual(looseEnds(L, z: 0), 0)
    }

    func testNoCornerWhereTwoLivePiecesMeetUnderATracedWall() {
        let L = plan([(V(0, 0), V(1.5, 0)), (V(1.5, 0), V(3, 0))], [(V(0, 0), V(3, 0), true, true)])
        XCTAssertFalse(verticals(L).contains { abs($0.a.x - 1.5) < 0.2 })
        XCTAssertEqual(verticals(L).count, 2)
        XCTAssertEqual(length(horizontals(L).filter { abs($0.a.z) < 1e-9 }), 3, accuracy: 1e-9, "the edge once, not twice")
    }

    func testNoCornerWhereTwoLiveWallsCarryStraightOn() {
        let L = plan([(V(0, 0), V(1.5, 0)), (V(1.5, 0.02), V(3, 0.03))], [])
        XCTAssertFalse(verticals(L).contains { abs($0.a.x - 1.5) < 0.2 })
        XCTAssertEqual(verticals(L).count, 2)
    }

    func testTraceStopsAtConnectedCornersEvenWhenSplitOrReversed() {
        let split = [(V(0, 0), V(1, 0)), (V(1, 0), V(4, 0))] + Array(square.dropFirst())
        for live in [square, split, [(V(0, 0.05), V(4, 0.05))] + square] {
            for (a, b) in [(V(-0.15, 0.01), V(4.15, 0.01)), (V(3.92, 0.06), V(0.08, 0.06))] {
                let lines = plan(live, [(a, b, true, true)])
                for z in [0.0, 2.4] {
                    let edge = horizontals(lines).filter { abs($0.a.z - z) < 1e-9 }
                    XCTAssertEqual(length(edge), 16, accuracy: 1e-8)
                    XCTAssertEqual(looseEnds(lines, z: z), 0)
                }
            }
        }
    }

    func testUnmatchedOverlappingTracesDrawOnceInEitherDirection() {
        let lines = plan([], [(V(0, 0), V(2, 0), true, false), (V(3, 0), V(1, 0), false, true)])
        for z in [0.02, 2.38] {
            let edge = horizontals(lines).filter { abs($0.a.z - z) < 1e-9 }
            XCTAssertEqual(length(edge), 3, accuracy: 1e-8)
            XCTAssertEqual(length(edge.filter(\.seen)), 2, accuracy: 1e-8)
        }
    }

    // MARK: - from one look to the next

    /// Codex: a traced wall wavering about 30 cm from the live wall flipped the whole stretch every look.
    func testAMatchHoldsWhileItsDistanceWaversAroundTheLimit() {
        var memory = Plan.Memory()
        var counts: [Int] = []
        for k in 0..<8 {
            let off = k.isMultiple(of: 2) ? 0.299 : 0.301
            let p = Plan.plan(live: [(V(0, 0), V(4, 0))], floor: 0, top: 2.4, traced: [(V(1, off), V(3, off), true, true)],
                              corners: [], tracedFloor: 0, tracedTop: 2.4, memory: &memory)
            counts.append(p.lines.count)
        }
        XCTAssertEqual(Set(counts).count, 1, "the same lines every look: \(counts)")
    }

    /// Codex: a leftover wavering about 20 cm long came and went every look.
    func testALeftoverHoldsWhileItsLengthWaversAroundTheLimit() {
        var memory = Plan.Memory()
        var counts: [Int] = []
        for k in 0..<8 {
            let rest = k.isMultiple(of: 2) ? 0.19 : 0.21
            let p = Plan.plan(live: [(V(0, 0), V(4, 0)), (V(4, 0), V(4, 4))], floor: 0, top: 2.4,
                              traced: [(V(rest, 0), V(4, 0), true, true)], corners: [], tracedFloor: 0, tracedTop: 2.4, memory: &memory)
            counts.append(p.lines.count)
        }
        XCTAssertEqual(Set(counts).count, 1, "the same lines every look: \(counts)")
    }

    func testAHeldMatchIsForgottenAfterThreeLooksWithoutIt() {
        var memory = Plan.Memory()
        let live: [(V, V)] = [(V(0, 0), V(4, 0))]
        func look(_ traced: [(V, V, Bool, Bool)]) -> Int {
            Plan.plan(live: live, floor: 0, top: 2.4, traced: traced, corners: [], tracedFloor: 0, tracedTop: 2.4, memory: &memory).lines.count
        }
        let near = (V(1, 0.29), V(3, 0.29), true, true), past = (V(1, 0.35), V(3, 0.35), true, true)
        _ = look([near])
        XCTAssertEqual(look([past]), look([near]), "held right after")
        for _ in 0..<4 { _ = look([]) }
        let fresh = look([past])
        var clean = Plan.Memory()
        XCTAssertEqual(fresh, Plan.plan(live: live, floor: 0, top: 2.4, traced: [past], corners: [], tracedFloor: 0, tracedTop: 2.4,
                                        memory: &clean).lines.count, "forgotten: judged as new")
    }

    func testAResetClearsTheMemory() {
        var memory = Plan.Memory()
        _ = Plan.plan(live: square, floor: 0, top: 2.4, traced: [(V(1, 0.29), V(3, 0.29), true, true)], corners: [],
                      tracedFloor: 0, tracedTop: 2.4, memory: &memory)
        XCTAssertFalse(memory.isEmpty)
        _ = Plan.plan(live: [], floor: 0, top: 2.4, traced: [], corners: [], tracedFloor: 0, tracedTop: 2.4, memory: &memory)
        XCTAssertTrue(memory.isEmpty)
    }

    // MARK: - the walls doors and windows go on

    /// Codex: tracing one wall dropped the doors and windows on the others, which were placed on the traced walls only.
    func testTheWallsForDoorsAndWindowsAreTheDrawnWalls() {
        var memory = Plan.Memory()
        let p = Plan.plan(live: square, floor: 0, top: 2.4, traced: [(V(0.05, 0.02), V(3.95, 0.03), true, false)], corners: [],
                          tracedFloor: 0, tracedTop: 2.4, memory: &memory)
        XCTAssertEqual(p.walls.count, 4)
        XCTAssertEqual(p.walls.map { simd_distance($0.0, $0.1) }.reduce(0, +), 16, accuracy: 1e-9)
        let floorLines = p.lines.filter { flat($0) && abs($0.a.z) < 1e-9 }
        XCTAssertEqual(floorLines.count, p.walls.count, "the same walls the foot is drawn on")
    }
}
