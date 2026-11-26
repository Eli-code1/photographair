import XCTest
import simd
@testable import IndoorAirMapperCore

/// Second review of task 108, m-new-6: the search for agreeing places runs only when a reading could change the
/// answer: not for the aim resting on a spot already read, nor for a reading no other one agrees with.
final class LiveTopsJudgingTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

    func testTheAgreementSearchRunsOnlyWhenAReadingCouldChangeTheAnswer() throws {
        let desk = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([desk])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        for (x, z) in [(1.0, 1.3), (1.3, 1.7), (1.9, 1.35)] as [(Float, Float)] { live.read(SIMD3(x, deskY, z), normal: up) }
        live.read(SIMD3(1.5, deskY, 1.5), normal: up, from: .aim)
        let judged = live.judgements
        // The aim resting on one spot, 15 times a second for 4 s.
        for step in 0..<60 { live.read(SIMD3(1.5 + Float(step % 3) * 0.005, deskY + 0.001, 1.5), normal: up, from: .aim) }
        XCTAssertEqual(live.judgements, judged, "the same place read again changes nothing")
        // A monitor's foot no other reading agrees with.
        live.read(SIMD3(1.2, deskY + 0.1, 1.6), normal: up)
        XCTAssertEqual(live.judgements, judged)
        live.read(SIMD3(1.7, deskY + 0.002, 1.6), normal: up)
        XCTAssertEqual(live.judgements, judged + 1, "a new place on the desk is judged")
        XCTAssertEqual(live.state(of: desk.id).drawnY ?? 0, deskY, accuracy: 0.004)
    }
}
