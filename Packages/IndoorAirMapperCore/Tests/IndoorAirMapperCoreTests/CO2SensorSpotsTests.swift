import XCTest
@testable import IndoorAirMapperCore

/// Which placed CO2 sensors the 3D review shows: the running reading's and the past readings',
/// one marker for one spot, and nothing for a position that can't be drawn.
final class CO2SensorSpotsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ position: CodableVector3?, minutes: Double = 0, running: Bool = false) -> CO2Session {
        let started = start.addingTimeInterval(minutes * 60)
        var session = CO2Session(roomID: UUID(), sensorID: "Aranet4 1", purpose: .spotReading, startedAt: started, placement: CO2SensorPlacement(position: position, heightMeters: nil), notes: "")
        if !running { session.stoppedAt = started.addingTimeInterval(600) }
        return session
    }

    private func point(_ x: Float, _ y: Float = 1, _ z: Float = 0) -> CodableVector3 {
        CodableVector3(x: x, y: y, z: z)
    }

    func testNoSessionsAndNoPlacedSensorGiveNoSpots() {
        XCTAssertEqual(CO2SensorSpots.spots(from: []), [])
        XCTAssertEqual(CO2SensorSpots.spots(from: [session(nil), session(nil, running: true)]), [])
    }

    func testARunningReadingAndAPastReadingBothShow() {
        let past = session(point(1), minutes: 0)
        let running = session(point(3), minutes: 60, running: true)
        let spots = CO2SensorSpots.spots(from: [past, running])
        XCTAssertEqual(spots.map(\.position), [point(3), point(1)])
    }

    func testTheRunningReadingComesFirstEvenWhenAPastOneIsNewer() {
        let running = session(point(3), minutes: 0, running: true)
        let newerPast = session(point(1), minutes: 60)
        XCTAssertEqual(CO2SensorSpots.spots(from: [newerPast, running]).map(\.position), [point(3), point(1)])
    }

    func testPastReadingsAreNewestFirstWhateverOrderTheyCameIn() {
        let old = session(point(1), minutes: 0)
        let new = session(point(3), minutes: 60)
        XCTAssertEqual(CO2SensorSpots.spots(from: [old, new]).map(\.position), [point(3), point(1)])
        XCTAssertEqual(CO2SensorSpots.spots(from: [new, old]).map(\.position), [point(3), point(1)])
    }

    func testReadingsAtOneSpotShowOneMarkerAtTheNewestPlace() {
        let old = session(point(1), minutes: 0)
        let new = session(point(1.05), minutes: 60)
        let spots = CO2SensorSpots.spots(from: [old, new])
        XCTAssertEqual(spots.count, 1)
        XCTAssertEqual(spots.first?.position, point(1.05))
        XCTAssertEqual(spots.first?.sessionIDs, [new.id, old.id])
    }

    func testARunningReadingKeepsItsPlaceWhenItSharesASpotWithANewerPastOne() {
        let running = session(point(1), minutes: 0, running: true)
        let past = session(point(1.05), minutes: 60)
        let spots = CO2SensorSpots.spots(from: [past, running])
        XCTAssertEqual(spots.map(\.position), [point(1)])
    }

    func testTheSameSpotDistanceDecides() {
        let limit = CO2SensorSpots.sameSpotMeters
        let close = CO2SensorSpots.spots(from: [session(point(0), minutes: 0), session(point(limit * 0.99), minutes: 1)])
        XCTAssertEqual(close.count, 1)
        let apart = CO2SensorSpots.spots(from: [session(point(0), minutes: 0), session(point(limit * 1.01), minutes: 1)])
        XCTAssertEqual(apart.count, 2)
    }

    /// A height difference counts too: on the desk and on the shelf above it are two places.
    func testASensorStraightAboveAnotherIsAnotherSpot() {
        let spots = CO2SensorSpots.spots(from: [session(point(1, 0.8), minutes: 0), session(point(1, 1.6), minutes: 1)])
        XCTAssertEqual(spots.count, 2)
    }

    /// A row of small steps doesn't slide into one marker: each is measured from the spot's own place.
    func testDistanceIsMeasuredFromTheSpotAndDoesNotChainAlongARow() {
        let step = CO2SensorSpots.sameSpotMeters * 0.8
        let sessions = (0..<3).map { session(point(Float($0) * step), minutes: Double(-$0)) }
        XCTAssertEqual(CO2SensorSpots.spots(from: sessions).map(\.position), [point(0), point(step * 2)])
    }

    func testAPositionThatIsNotFiniteIsLeftOut() {
        let bad: [Float] = [.nan, .infinity, -.infinity]
        for value in bad {
            let sessions = [session(point(value)), session(CodableVector3(x: 0, y: value, z: 0)), session(CodableVector3(x: 0, y: 0, z: value), running: true)]
            XCTAssertEqual(CO2SensorSpots.spots(from: sessions), [], "\(value)")
        }
        let good = session(point(1), minutes: 1)
        XCTAssertEqual(CO2SensorSpots.spots(from: [session(point(.nan)), good]).map(\.position), [point(1)])
    }

    /// The marker's words pass the word checks with the other CO2 texts.
    func testTheWordsAreChecked() {
        XCTAssertEqual(CO2SessionText.sensorMarker, "CO2 sensor")
        XCTAssertEqual(ReviewLayer.co2Sensors.title, CO2SessionText.sensorMarkersLayer)
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.sensorMarker))
        XCTAssertTrue(CO2SessionText.allTexts.contains(CO2SessionText.sensorMarkersLayer))
    }

    // MARK: Where the label goes

    private let dot = CGPoint(x: 100, y: 100)
    private let size = CGSize(width: 80, height: 20)

    private func place(occupied: [CGRect]) -> CGRect {
        CO2SensorLabelPlace.rect(dot: dot, dotRadius: 8, labelSize: size, occupied: occupied)
    }

    func testTheLabelGoesAboveTheDotWhenThatIsFree() {
        let rect = place(occupied: [])
        XCTAssertEqual(rect.midX, dot.x)
        XCTAssertEqual(rect.maxY, dot.y - 8 - CO2SensorLabelPlace.gapPoints)
    }

    func testTheLabelNeverCoversItsOwnDot() {
        let circle = CGRect(x: dot.x - 8, y: dot.y - 8, width: 16, height: 16)
        let above = place(occupied: [])
        let below = place(occupied: [above])
        let right = place(occupied: [above, below])
        let left = place(occupied: [above, below, right])
        for rect in [above, below, right, left] { XCTAssertFalse(rect.intersects(circle), "\(rect)") }
    }

    func testTheLabelTriesBelowThenRightThenLeft() {
        let above = place(occupied: [])
        let below = place(occupied: [above])
        XCTAssertGreaterThan(below.minY, dot.y)
        XCTAssertEqual(below.midX, dot.x)
        let right = place(occupied: [above, below])
        XCTAssertGreaterThan(right.minX, dot.x)
        XCTAssertEqual(right.midY, dot.y)
        let left = place(occupied: [above, below, right])
        XCTAssertLessThan(left.maxX, dot.x)
        XCTAssertEqual(left.midY, dot.y)
    }

    func testWithNoFreePlaceTheLabelStaysAbove() {
        let everywhere = CGRect(x: -1000, y: -1000, width: 3000, height: 3000)
        XCTAssertEqual(place(occupied: [everywhere]), place(occupied: []))
    }

    func testALabelFarAwayChangesNothing() {
        XCTAssertEqual(place(occupied: [CGRect(x: 500, y: 500, width: 80, height: 20)]), place(occupied: []))
    }
}
