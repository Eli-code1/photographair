import XCTest
@testable import IndoorAirMapperCore

/// The owner, 2026-11-06: "Next steps:" and a bulleted list in place of "You can go now", and a plain
/// word when enough has been read. The rule for enough is the coach's own (`CO2ReadingCoach`, built on
/// `CO2AirRules`); nothing new is decided here.
final class CO2NextStepsTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func session() -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: nil), notes: "")
    }
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
    private func steps(_ minutes: Double, _ look: CO2ReadingCoach.Look) -> CO2NextSteps {
        CO2NextSteps.make(session: session(), now: at(minutes), look: look, timeZone: utc)
    }
    private var cameBack: String {
        CO2SessionText.stopDate(CO2LogLimit.reminderDate(for: session()), timeZone: utc)
    }

    func testTheHeadingIsNextSteps() {
        XCTAssertEqual(CO2SessionText.nextStepsHeading, "Next steps:")
    }

    func testAFreshReadingLeavesTheSensorAndComesBack() {
        let result = steps(0.5, .tooSoon)
        XCTAssertNil(result.runningFor, "no length to say yet")
        XCTAssertNil(result.lead)
        XCTAssertEqual(result.steps[0], "Leave the sensor where it is.")
        XCTAssertTrue(result.steps.contains("Let it run with people in the room as usual, then leave it empty for about 2 hours before you stop."))
        XCTAssertEqual(result.steps.last, "Come back by \(cameBack) to tap Stop.")
    }

    func testTheLengthIsItsOwnLineNotAStep() {
        XCTAssertEqual(steps(9.9, .tooSoon).runningFor, "Running for 9 min")
        XCTAssertEqual(steps(130, .tooSoon).runningFor, "Running for 2 h 10 min")
        XCTAssertFalse(steps(130, .tooSoon).steps.contains { $0.hasPrefix("Running") })
    }

    func testOnceItHasRunLongEnoughTheLetItRunStepGoes() {
        let result = steps(Double(CO2AirRules.promisedMinutes + 1), .tooSoon)
        XCTAssertFalse(result.steps.contains { $0.hasPrefix("Let it run") })
    }

    /// Build 84: CO2 that never fell in an empty room asks to leave the room. Build 85: what to tap at Stop shows on the
    /// stopped reading, not here (the owner: "that will be evident after but confusing before").
    func testNoFallInAnEmptyRoomAsksToLeaveTheRoom() {
        let result = steps(60, .needsEmptyRoom)
        XCTAssertEqual(result.lead, CO2SessionText.coachNeedsEmptyRoom)
        XCTAssertTrue(result.steps.contains("Leave the room for about 2 hours, and close the door behind you."))
        XCTAssertFalse(result.steps.contains { $0.hasPrefix("When you stop") })
    }

    func testEnoughSaysSoPlainlyAndLetsThePersonStopWhenTheyLike() {
        let result = steps(60, .canTry)
        XCTAssertEqual(result.lead, "If everyone had left when CO2 fell, there's enough for the air exchange.")
        XCTAssertEqual(result.steps.first, "Tap Stop whenever you like (a longer reading still helps).")
        XCTAssertFalse(result.steps.contains { $0.hasPrefix("When you stop") }, "the stopped reading's form asks what happened")
        XCTAssertFalse(result.steps.contains("Leave the sensor where it is."))
    }

    func testNoRoomSizeIsNotEnough() {
        let result = steps(60, .needsScan)
        XCTAssertNil(result.lead)
        XCTAssertEqual(result.note, CO2SessionText.airNeedsScan)
    }

    func testPastTheReminderDateStopIsTheOnlyStep() {
        let result = steps(4380, .canTry)
        XCTAssertNil(result.lead)
        XCTAssertEqual(result.steps, ["Tap Stop soon so nothing's lost."])
        XCTAssertEqual(result.runningFor, "Running for 3 days 1 h")
    }

    func testPastTheSensorsLimitSaysWhatWasLostThenTapStop() {
        let result = steps(5100, .tooSoon)
        XCTAssertEqual(result.lead, "The sensor has already lost some of the earliest minutes.")
        XCTAssertEqual(result.steps, ["Tap Stop soon to keep the rest."])
    }

    func testEveryTextIsCalmAndPlain() {
        let all = [steps(0.5, .tooSoon), steps(60, .needsEmptyRoom), steps(60, .fallUnderWay), steps(60, .fallNeedsALittleLonger), steps(60, .canTry), steps(60, .needsScan), steps(4380, .tooSoon), steps(5100, .tooSoon)]
        let texts = all.flatMap { [$0.runningFor, $0.lead, $0.note].compactMap { $0 } + $0.steps } + [CO2SessionText.nextStepsHeading]
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.lowercased().contains("please"), text)
            for word in ["tracking", "frame", "coordinate", "relocalize", "features", "settl"] {
                XCTAssertFalse(text.lowercased().contains(word), text)
            }
        }
        for text in texts where text != CO2SessionText.nextStepsHeading && !text.hasPrefix("Running for") && !text.hasPrefix("Come back by") && !text.hasPrefix("Tap Stop by") && !text.hasPrefix("Let it run") && !text.hasPrefix("It stops by itself on") {
            XCTAssertTrue(CO2SessionText.allTexts.contains(text), text)
        }
    }

    func testThePlacementLineKeepsTheHeightAndDropsTheCamera() {
        XCTAssertEqual(CO2SessionText.placement(CO2SensorPlacement(position: CodableVector3(x: 0, y: 1, z: 0), heightMeters: 1.2)), "1.2 m up")
        XCTAssertEqual(CO2SessionText.placement(.notPlaced(heightMeters: 0.75)), "0.75 m up")
        XCTAssertNil(CO2SessionText.placement(.notPlaced(heightMeters: nil)))
        XCTAssertNil(CO2SessionText.placement(CO2SensorPlacement(position: CodableVector3(x: 0, y: 1, z: 0), heightMeters: nil)))
    }

    /// Build 85: the room's door stays closed for the whole reading, so the step sits right after "Leave the sensor".
    func testTheDoorStepFollowsLeaveTheSensorInEveryListThatKeepsTheSensorRunning() {
        XCTAssertEqual(CO2SessionText.nextKeepTheDoorClosed, "Keep the door closed for the whole reading, so the room's air doesn't spread into the rest of the building.")
        for look in [CO2ReadingCoach.Look.tooSoon, .needsEmptyRoom, .fallUnderWay, .fallNeedsALittleLonger, .needsScan] {
            let result = steps(60, look)
            XCTAssertEqual(result.steps.first, CO2SessionText.nextLeaveTheSensor, "\(look)")
            XCTAssertEqual(result.steps.dropFirst().first, CO2SessionText.nextKeepTheDoorClosed, "\(look)")
        }
        XCTAssertFalse(steps(60, .canTry).steps.contains(CO2SessionText.nextKeepTheDoorClosed))
        let stopSoon = CO2NextSteps.make(session: session(), now: CO2LogLimit.reminderDate(for: session()).addingTimeInterval(60), look: .tooSoon, timeZone: utc)
        XCTAssertFalse(stopSoon.steps.contains(CO2SessionText.nextKeepTheDoorClosed))
    }
}
