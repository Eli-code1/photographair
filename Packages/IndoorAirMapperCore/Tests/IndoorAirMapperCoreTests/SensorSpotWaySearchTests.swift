import XCTest
import simd
@testable import IndoorAirMapperCore

/// Review S2 of task 104: with no way through, the search ran again every second for the whole visit, on the main
/// thread. A known no-way is not searched again until the person has moved half a metre; one search at a time.
final class SensorSpotWaySearchTests: XCTestCase {
    private let way = SensorSpotWay(points: [SIMD3(0, 0, 0), SIMD3(4, 0, 0)], chevrons: [])

    func testANoWayIsNotSearchedAgainFromTheSamePlace() {
        var search = SensorSpotWaySearch()
        let here = SIMD3<Float>(1, 1.3, 1)
        XCTAssertTrue(search.shouldSearch(person: here, way: nil, now: 0), "the first look searches")
        search.started(from: here, at: 0)
        XCTAssertFalse(search.shouldSearch(person: SIMD3(3, 1.3, 3), way: nil, now: 5), "one search at a time")
        search.ended()
        XCTAssertFalse(search.shouldSearch(person: here, way: nil, now: 10), "no way from here, still none")
        XCTAssertFalse(search.shouldSearch(person: SIMD3(1.3, 1.3, 1.2), way: nil, now: 10), "a step on the spot")
        XCTAssertFalse(search.shouldSearch(person: SIMD3(1, 0.5, 1), way: nil, now: 10), "crouching moves nothing seen from above")
        XCTAssertTrue(search.shouldSearch(person: SIMD3(1.6, 1.3, 1), way: nil, now: 10), "moved 0.6 m: maybe there is a way from here")
        XCTAssertFalse(search.shouldSearch(person: SIMD3(1.6, 1.3, 1), way: nil, now: 0.5), "at most once a second")
    }

    /// Review 2, S4: a way from outside the room starts inside its door, more than 0.5 m from a person standing in
    /// the hall, and was searched again every second while they stood there.
    func testAWayThatStartsAwayFromAStillPersonIsSearchedOnce() {
        var search = SensorSpotWaySearch()
        let inTheHall = SIMD3<Float>(-1, 1.3, 0)
        var searches = 0
        var now: TimeInterval = 0
        var found: SensorSpotWay?
        while now < 5 {
            if search.shouldSearch(person: inTheHall, way: found, now: now) {
                searches += 1
                search.started(from: inTheHall, at: now)
                search.ended()
                found = way
            }
            now += 1.0 / 15
        }
        XCTAssertEqual(searches, 1)
        XCTAssertTrue(search.shouldSearch(person: SIMD3(-1.6, 1.3, 0), way: way, now: 6), "moved 0.6 m and still off the way")
    }

    /// Task 116: from 0.8 m off it (build 99 made it again from 0.5 m, every second while the owner walked).
    func testAWayIsSearchedAgainOnlyOnceThePersonLeavesIt() {
        var search = SensorSpotWaySearch()
        search.started(from: SIMD3(0, 1.3, 0), at: 0)
        search.ended()
        XCTAssertFalse(search.shouldSearch(person: SIMD3(2, 1.3, 0.3), way: way, now: 5), "on the way")
        XCTAssertFalse(search.shouldSearch(person: SIMD3(2, 1.3, 0.6), way: way, now: 5), "0.6 m off it: still on it")
        XCTAssertTrue(search.shouldSearch(person: SIMD3(2, 1.3, 0.9), way: way, now: 5), "0.9 m off it")
        XCTAssertFalse(search.shouldSearch(person: SIMD3(2, 1.3, 0.9), way: way, now: 0.4), "not within a second of the last")
    }
}
