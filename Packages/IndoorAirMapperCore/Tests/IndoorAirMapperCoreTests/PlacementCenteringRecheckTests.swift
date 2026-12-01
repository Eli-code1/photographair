import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 148 review: task 143 moves each suggestion after its rules were measured (`PlacementGuidanceAdvisor.centered`,
/// so the device's footprint stands where it fit). With the AerosolSense's cap near the middle and 3 cm right, two
/// suggestions in the demo classroom that were 1.5 m apart where they were measured ended up 1.49 m apart. The rules a
/// move can break are now checked again where each spot ends up, and a spot that fails there is left out.
final class PlacementCenteringRecheckTests: XCTestCase {
    private let g = PlacementGuidance.generalGuidance
    private let spacing: Float = 1.5

    private func spot(_ x: Float, _ z: Float = 0) -> PlacementGuidanceSpot {
        let base = SIMD3<Float>(x, 0, z)
        return PlacementGuidanceSpot(
            candidate: PlacementCandidate(position: base, surfaceHeightAboveFloorMeters: 0, supportingObject: nil),
            baseHeightAboveFloorMeters: 0, intakeHeightAboveFloorMeters: 0.368, onStand: false,
            basePosition: base, intakePosition: base + SIMD3(0, 0.368, 0)
        )
    }

    private func moved(_ spot: PlacementGuidanceSpot, by move: SIMD3<Float>) -> PlacementGuidanceSpot {
        PlacementGuidanceSpot(
            candidate: spot.candidate, baseHeightAboveFloorMeters: spot.baseHeightAboveFloorMeters, intakeHeightAboveFloorMeters: spot.intakeHeightAboveFloorMeters,
            onStand: spot.onStand, basePosition: spot.basePosition + move, intakePosition: spot.intakePosition + move
        )
    }

    private let noFacing = PlacementFacingAdvice(yawRadians: nil, sentence: "", measured: [], rulesGivenUp: [])

    private func pick(_ measured: PlacementGuidanceSpot, move: SIMD3<Float> = .zero) -> PlacementGuidancePick {
        PlacementGuidancePick(measured: measured, spot: moved(measured, by: move), facing: noFacing)
    }

    private func picked(_ ranked: [PlacementGuidanceSpot], place: (PlacementGuidanceSpot) -> PlacementGuidancePick?) -> [SIMD3<Float>] {
        PlacementGuidanceAdvisor.pickSpaced(ranked, count: 2, spacing: spacing, maximumMove: 0.05, place: place).map(\.measured.basePosition)
    }

    /// Two spots 1.52 m apart pass the spacing where they were measured; the move takes the second 3 cm toward the first,
    /// so it is left out and the next spot in rank is suggested instead.
    func testASpotTheMoveBringsTooCloseIsLeftOut() {
        let first = spot(0), second = spot(1.52), third = spot(0, 2)
        let unmoved = picked([first, second, third]) { self.pick($0) }
        XCTAssertEqual(unmoved, [first.basePosition, second.basePosition], "apart enough before the move")
        let towardTheFirst = picked([first, second, third]) { spot in
            self.pick(spot, move: spot.basePosition.x > 1 ? SIMD3(-0.03, 0, 0) : .zero)
        }
        XCTAssertEqual(towardTheFirst, [first.basePosition, third.basePosition], "1.49 m apart after the move: the third is suggested")
    }

    /// A spot whose moved position breaks a rule (`place` gives nil) is left out like any failing candidate.
    func testASpotThatFailsWhereItEndsUpIsLeftOut() {
        let first = spot(0), second = spot(2), third = spot(0, 2)
        let result = picked([first, second, third]) { spot in spot.basePosition == second.basePosition ? nil : self.pick(spot) }
        XCTAssertEqual(result, [first.basePosition, third.basePosition])
    }

    /// A spot too close to a pick even after the largest move is skipped without being moved and measured again.
    func testASpotFarTooCloseIsNotMeasuredAgain() {
        var placed: [Float] = []
        let result = picked([spot(0), spot(1.0), spot(1.46), spot(3)]) { spot in
            placed.append(spot.basePosition.x)
            return self.pick(spot, move: spot.basePosition.x > 1.4 && spot.basePosition.x < 2 ? SIMD3(0.045, 0, 0) : .zero)
        }
        XCTAssertEqual(result.map(\.x), [0, 1.46], "1.46 m moved 4.5 cm away is 1.505 m apart")
        XCTAssertEqual(placed, [0, 1.46], "1.0 m apart can't make 1.5 m with a 5 cm move")
    }

    /// The demo classroom case that showed it: every AerosolSense suggestion is at least the spacing from the others
    /// where it is suggested, and measured there it breaks no rule.
    func testTheDemoClassroomSuggestionsKeepTheirRulesWhereTheyEndUp() throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "AerosolSense", now: date)
        XCTAssertEqual(result.suggestions.count, 3)
        XCTAssertGreaterThan(PlacementGuidanceAdvisor.centeringDistance(samplerKind: "AerosolSense"), 0.04, "the AerosolSense's spots move")
        for (index, first) in result.suggestions.enumerated() {
            XCTAssertFalse(first.whyHere.contains { $0.mark == .notSuggested }, first.label)
            for second in result.suggestions.dropFirst(index + 1) {
                XCTAssertGreaterThanOrEqual(simd_distance(first.basePosition.simd, second.basePosition.simd), Float(g.minimumSpacingBetweenSuggestionsMeters))
            }
            for placed in bundle.annotations.samplers {
                XCTAssertGreaterThanOrEqual(simd_distance(first.intakePosition.simd, placed.transform.position), Float(g.otherSamplerMinimumMeters))
            }
        }
    }

    func testHowFarEachTypeMoves() {
        XCTAssertEqual(PlacementGuidanceAdvisor.centeringDistance(samplerKind: "AerosolSense"), simd_length(SIMD2<Float>(0.03, 0.035)), accuracy: 0.002)
        XCTAssertEqual(PlacementGuidanceAdvisor.centeringDistance(samplerKind: "Other"), 0)
        XCTAssertEqual(PlacementGuidanceAdvisor.centeringDistance(samplerKind: nil), 0)
    }
}
