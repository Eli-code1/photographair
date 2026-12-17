import XCTest
@testable import IndoorAirMapperCore

/// Task 126: the visit scorer reads the text of a flight log and gives one score per camera visit. Every log line
/// here is made up for the test, with made-up room ids.
final class VisitScoreTests: XCTestCase {
    private let roomOne = "AAAA1111-0000-4000-8000-000000000001"
    private let roomTwo = "BBBB2222-0000-4000-8000-000000000002"

    /// One recorder line at a second of a made-up day, in the recorder's own form.
    private func line(_ second: Double, _ category: String, _ message: String) -> String {
        let whole = Int(second)
        let millis = Int(((second - Double(whole)) * 1000).rounded())
        let time = String(format: "2026-01-01T10:%02d:%02d.%03dZ", whole / 60, whole % 60, millis)
        return "\(time) | \(category) | \(message)"
    }

    private func heights(_ second: Double, base: String, at: String) -> String {
        line(second, "sensor", "co2 guide sensor heights aboveFloor base=\(base) green=none liveTop=none reading=\(base) at=\(at)")
    }

    /// A come back visit with everything today's recorder writes, and a ghost that flickers.
    private func flickerVisit(room: String, from start: Double = 0) -> [String] {
        [
            line(start + 0.0, "annotate", "prepare roomActive=false comesBack=true [isRunning=false frameAge=nones tracking=noFrame light=none points=none]"),
            line(start + 0.1, "ar", "come back: start from the saved map room=\(room) anchors=12 marker=true again=false"),
            line(start + 0.1, "annotate", "come back started=true [isRunning=true tracking=noFrame light=none]"),
            line(start + 1.0, "annotate", "camera view tick=1 drawn=60 brightness=0.5 [isRunning=true tracking=relocalizing light=800]"),
            line(start + 4.3, "ar", "come back: ROOM FOUND after 4.2 s, tracking on the way initializing>relocalizing>normal, marker off the origin by 0.0001 m 0.002 degrees [tracking=normal light=1200]"),
            line(start + 5.0, "ar", "come back correction: applied shift=0.050 m (x=0.040 y=0.010 z=0.020) turn=1.20 degrees wallSamples=150 residual=0.010 m settleSamples=300"),
            line(start + 5.0, "ar", "position check passed: 400 depth samples, 0 anchor samples, verdict=aligned reason=none walls=90/120 directions=2 floorSamples=40 floorOffset=0.010"),
            line(start + 5.0, "ar", "position check findings kind=small passes=true findings=wallHardlySeen"),
            line(start + 5.0, "ar", "position check direction facing=10 samples=60 share=0.90 asked=0.50 front=0.02 frontMedian=1.2 behind=0.05 behindMedian=1.1 inOpening=0"),
            line(start + 5.0, "ar", "position check direction facing=100 samples=30 share=0.60 asked=0.25 front=0.20 frontMedian=2.0 behind=0.10 behindMedian=1.4 inOpening=0"),
            line(start + 5.0, "ar", "come back measures: placingOpened=6.0 s found=true foundAfter=4.2 s correction=applied shift=0.050 m (x=0.040 y=0.010 z=0.020) turn=1.20 degrees wallSamples=150 residual=0.010 m confirmed=pending corners=notOffered"),
            line(start + 6.0, "sensor", "co2 guide strip drawn start=0.00 end=0.00 ofRoute=0.00 faintTo=0.00 opacity=0.00 hiddenBecause=noRoute"),
            line(start + 6.1, "sensor", "co2 guide path made length=2.50 corners=1 fromADoor=false straight=false spotAway=2.90"),
            line(start + 6.1, "sensor", "co2 guide strip drawn start=0.25 end=2.70 ofRoute=2.70 faintTo=2.70 opacity=0.90 hiddenBecause=none"),
            line(start + 8.0, "sensor", "co2 guide phase far to close distance=1.55"),
            heights(start + 8.0, base: "0.900", at: "atTheSpot"),
            heights(start + 8.1, base: "0.050", at: "atTheAim"),
            heights(start + 8.2, base: "0.900", at: "atTheSpot"),
            heights(start + 8.3, base: "0.300", at: "atTheAim"),
            heights(start + 8.4, base: "0.900", at: "atTheSpot"),
            heights(start + 8.5, base: "0.320", at: "atTheAim"),
            line(start + 9.0, "sensor", "co2 guide phase close to onGreen distance=0.40"),
            line(start + 12.0, "sensor", "co2 guide path made length=1.75 corners=0 fromADoor=false straight=true spotAway=1.80"),
            line(start + 12.0, "sensor", "co2 guide strip drawn start=0.25 end=1.75 ofRoute=1.75 faintTo=1.75 opacity=0.90 hiddenBecause=reachedTheEnd"),
            heights(start + 25.0, base: "0.900", at: "atTheSpot"),
            line(start + 26.0, "sensor", "co2 guide phase onGreen to close distance=0.62"),
            line(start + 30.0, "annotate", "close [isRunning=true tracking=normal light=950]"),
            line(start + 30.0, "ar", "endRoom room=\(room)"),
        ]
    }

    private func score(_ lines: [String]) -> [VisitScore] {
        VisitScorer.visits(inLog: lines.joined(separator: "\n"))
    }

    func testAVisitWithFlicker() throws {
        let visits = score(flickerVisit(room: roomOne))
        XCTAssertEqual(visits.count, 1)
        let visit = try XCTUnwrap(visits.first)
        XCTAssertEqual(visit.kind, .comeBack)
        XCTAssertEqual(visit.roomID, "AAAA1111")
        XCTAssertTrue(visit.isComplete)
        XCTAssertEqual(try XCTUnwrap(visit.lengthSeconds), 30, accuracy: 0.01)
        XCTAssertEqual(visit.roomFoundSeconds, 4.2)
        XCTAssertFalse(visit.roomFoundByCorners)
        XCTAssertEqual(visit.placingOpenSeconds, 6.0)
        XCTAssertEqual(visit.check?.outcome, "passed")
        XCTAssertEqual(visit.check?.verdict, "aligned")
        XCTAssertEqual(visit.check?.directions, 2)
        XCTAssertEqual(visit.check?.facings, [10, 100])
        XCTAssertEqual(visit.check?.findings, "wallHardlySeen")
        XCTAssertEqual(visit.correction, "applied")
        XCTAssertNil(visit.correctionReason)
        XCTAssertEqual(visit.shiftMeters, 0.05)
        XCTAssertEqual(visit.turnDegrees, 1.2)
        XCTAssertEqual(visit.phases, ["far", "close", "onGreen"])
        XCTAssertEqual(visit.closestPhaseChangeMeters, 0.40)
        // Spot, aim, spot, aim, spot, aim within half a second, then the spot again 16.5 s later: 6 switches, 5 of
        // them in the busiest 10 s.
        XCTAssertEqual(visit.ghostMoves, 6)
        XCTAssertEqual(visit.ghostMostIn10Seconds, 5)
        XCTAssertEqual(try XCTUnwrap(visit.largestBaseJumpMeters), 0.85, accuracy: 0.0001)
        XCTAssertEqual(visit.pathLengthsMeters, [2.50, 1.75])
        XCTAssertEqual(visit.hiddenBecause, ["noRoute", "reachedTheEnd"])
        XCTAssertEqual(visit.lightLowest, 800)
        XCTAssertEqual(visit.lightHighest, 1200)
        XCTAssertNil(visit.summary)
    }

    func testAVisitWithNoGhost() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(0.1, "annotate", "come back started=true"),
            line(0.2, "sensor", "co2 sensor zones room=\(roomOne) zones=3 patches=1"),
            line(3.0, "ar", "come back: ROOM FOUND after 2.9 s, tracking on the way initializing>normal"),
            line(4.0, "ar", "come back correction: none reason=cannotTell samplesDoNotAgree settleSamples=400"),
            line(4.0, "ar", "position check passed: 300 depth samples, verdict=aligned reason=none walls=80/100 directions=3"),
            heights(6.0, base: "0.950", at: "atTheSpot"),
            heights(6.5, base: "0.952", at: "atTheSpot"),
            heights(7.0, base: "0.949", at: "atTheSpot"),
            line(9.0, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(visit.roomID, "AAAA1111")
        XCTAssertEqual(visit.ghostMoves, 0)
        XCTAssertEqual(visit.ghostMostIn10Seconds, 0)
        XCTAssertEqual(try XCTUnwrap(visit.largestBaseJumpMeters), 0.003, accuracy: 0.0001)
        XCTAssertEqual(visit.correction, "none")
        XCTAssertEqual(visit.correctionReason, "cannotTell samplesDoNotAgree")
        XCTAssertNil(visit.shiftMeters, "no shift was logged, so none is guessed")
        XCTAssertNil(visit.placingOpenSeconds, "no come back measures line, so not logged")
        XCTAssertEqual(visit.check?.facings, [])
        XCTAssertNil(visit.lightLowest)
        XCTAssertEqual(visit.phases, [])
        XCTAssertNil(visit.closestPhaseChangeMeters)
        XCTAssertNil(visit.hiddenBecause, "no strip line, so not logged rather than none")
    }

    func testAVisitWithoutAnySensorLinesSaysNotLogged() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(2, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertNil(visit.ghostMoves)
        XCTAssertNil(visit.ghostMostIn10Seconds)
        XCTAssertNil(visit.largestBaseJumpMeters)
        XCTAssertNil(visit.roomFoundSeconds)
        XCTAssertNil(visit.check)
        XCTAssertNil(visit.correction)
    }

    func testTwoVisitsInOneLog() throws {
        var lines = [
            line(0, "app", "launch version=0.1.0 build=1"),
            line(1, "ar", "beginRoom room=\(roomTwo) generation=1"),
            line(60, "annotate", "prepare roomActive=true comesBack=false"),
            line(61, "sensor", "co2 guide strip drawn start=0.00 end=0.00 hiddenBecause=placed"),
            line(62, "annotate", "close [tracking=normal light=700]"),
            line(62, "ar", "endRoom room=\(roomTwo)"),
        ]
        lines += flickerVisit(room: roomOne, from: 100)
        let visits = score(lines)
        XCTAssertEqual(visits.count, 2)
        XCTAssertEqual(visits.map(\.kind), [.afterScan, .comeBack])
        XCTAssertEqual(visits.map(\.roomID), ["BBBB2222", "AAAA1111"])
        XCTAssertEqual(visits[0].hiddenBecause, ["placed"])
        XCTAssertNil(visits[0].roomFoundSeconds)
        XCTAssertEqual(visits[0].lightLowest, 700)
        XCTAssertEqual(visits[1].roomFoundSeconds, 4.2)
        XCTAssertEqual(visits[1].ghostMoves, 6)
        XCTAssertTrue(visits.allSatisfy(\.isComplete))
    }

    func testALogCutOffMidVisit() throws {
        let lines = Array(flickerVisit(room: roomOne).prefix(8))
        let visits = score(lines)
        XCTAssertEqual(visits.count, 1)
        let visit = try XCTUnwrap(visits.first)
        XCTAssertFalse(visit.isComplete)
        XCTAssertEqual(visit.roomFoundSeconds, 4.2)
        XCTAssertNil(visit.placingOpenSeconds)
        XCTAssertNil(visit.ghostMoves)
        XCTAssertEqual(visit.check?.outcome, "passed")
    }

    func testANewLaunchOrANewPrepareEndsAVisitThatNeverClosed() {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(1, "app", "launch version=0.1.0 build=1"),
            line(2, "annotate", "prepare roomActive=false comesBack=true"),
            line(3, "annotate", "prepare roomActive=false comesBack=true"),
            line(4, "annotate", "close"),
        ]
        let visits = score(lines)
        XCTAssertEqual(visits.map(\.isComplete), [false, false, true])
    }

    func testAComeBackStartedWithoutAPrepareStartsAVisitToo() throws {
        let lines = [
            line(0, "annotate", "come back started=true"),
            line(1, "ar", "endRoom room=\(roomOne)"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(visit.kind, .comeBack)
        XCTAssertEqual(visit.roomID, "AAAA1111")
        XCTAssertTrue(visit.isComplete)
    }

    func testUnknownLinesAreSkipped() {
        let plain = flickerVisit(room: roomOne)
        var noisy: [String] = [
            "",
            "not a recorder line at all",
            line(-5, "sensor", "co2 guide sensor heights aboveFloor base=0.100 at=atTheAim"),
            line(-4, "sensor", "co2 guide phase far to close distance=0.01"),
        ]
        for (index, text) in plain.enumerated() {
            noisy.append(text)
            if index == 3 {
                noisy += [
                    line(2, "ar", "something new the recorder says one day light=bright distance=nope"),
                    line(2, "weird", "co2 guide sensor heights aboveFloor base=abc at=atTheSpot"),
                    "2026-01-01T10:00:02.000Z | half a line",
                    line(2, "sensor", "co2 guide phase close"),
                    line(2, "sensor", "co2 guide path made length=lots"),
                ]
            }
        }
        let quiet = score(plain)
        let loud = score(noisy)
        XCTAssertEqual(loud.count, 1)
        XCTAssertEqual(loud.first?.ghostMoves, quiet.first?.ghostMoves)
        XCTAssertEqual(loud.first?.closestPhaseChangeMeters, quiet.first?.closestPhaseChangeMeters)
        XCTAssertEqual(loud.first?.pathLengthsMeters, quiet.first?.pathLengthsMeters)
        XCTAssertEqual(loud.first?.lightLowest, quiet.first?.lightLowest)
        XCTAssertEqual(loud.first?.largestBaseJumpMeters, quiet.first?.largestBaseJumpMeters)
        XCTAssertEqual(loud.first?.phases, quiet.first?.phases)
        XCTAssertTrue(score(["", "nothing here", line(1, "app", "launch version=0.1.0")]).isEmpty)
    }

    func testTheVisitScoreSummaryLineAfterClose() throws {
        // Task 127 writes the line when the screen closes: after "close", before the session's endRoom.
        var lines = flickerVisit(room: roomOne)
        lines.insert(
            line(30.0, "sensor", "visit score: build=102 found=13.5s placingOpen=16.0s spotError=0.13m greenSupport=0.44 overhang=0.12m ghostMoves=41 arrowsOnFurniture=0 arrowsPastWalls=0 noWayShown=0.0s light=930 somethingNew=yes room=Kitchen"),
            at: lines.count - 1)
        XCTAssertTrue(lines[lines.count - 3].contains("| close"))
        let visit = try XCTUnwrap(score(lines).first)
        let summary = try XCTUnwrap(visit.summary)
        XCTAssertEqual(summary["spotError"], "0.13m")
        XCTAssertEqual(summary["greenSupport"], "0.44")
        XCTAssertEqual(summary["ghostMoves"], "41")
        XCTAssertEqual(summary["noWayShown"], "0.0s")
        XCTAssertNil(summary["somethingNew"], "a key the scorer doesn't know is dropped")
        XCTAssertNil(summary["room"], "a name never reaches the card")
        XCTAssertEqual(summary.count, 11)
        XCTAssertEqual(visit.build, 102)
        XCTAssertEqual(VisitScorer.number("0.13m"), 0.13)
        XCTAssertEqual(VisitScorer.number("16.0s"), 16.0)
        XCTAssertEqual(VisitScorer.number("-2"), -2)
        XCTAssertNil(VisitScorer.number("yes"))
        // The summary line's own numbers never stand in for today's lines.
        XCTAssertEqual(visit.roomFoundSeconds, 4.2)
        XCTAssertEqual(visit.lightHighest, 1200, "the summary line's light is not a reading of the range")
    }

    func testASummaryLineBeforeCloseCountsToo() throws {
        var lines = flickerVisit(room: roomOne)
        lines.insert(line(29.9, "sensor", "visit score: spotError=0.20m"), at: lines.count - 2)
        XCTAssertEqual(score(lines).first?.summary?["spotError"], "0.20m")
    }

    func testASummaryLineAfterEndRoomOrANewVisitIsNotTheOldVisits() {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "annotate", "close"),
            line(5, "ar", "endRoom room=\(roomOne)"),
            line(6, "sensor", "visit score: spotError=0.30m"),
            line(10, "annotate", "prepare roomActive=false comesBack=true"),
            line(15, "annotate", "close"),
        ]
        let visits = score(lines)
        XCTAssertEqual(visits.count, 2)
        XCTAssertNil(visits[0].summary)
        XCTAssertNil(visits[1].summary)
    }

    func testOnlyKnownKeysWithNumbersAreKept() {
        XCTAssertEqual(
            VisitScorer.summaryValues("visit score: build=102 room=Kitchen name=Tester ghostMoves=lots spotError=0.13m =5 broken"),
            ["build": "102", "spotError": "0.13m"])
    }

    func testACornerLineUpCountsAsFoundSinceTheComeBackBegan() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(70, "ar", "corner line up: the room is set from the corners after 52.9 s since Line Up by Corners, 72.7 s since the come back began"),
            line(71, "ar", "come back measures: placingOpened=75.1 s found=true foundAfter=none s correction=none reason=cannotTell corners=linedUp"),
            line(72, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(visit.roomFoundSeconds, 72.7)
        XCTAssertTrue(visit.roomFoundByCorners)
        XCTAssertEqual(visit.placingOpenSeconds, 75.1)
    }

    func testAMeasuredShiftWithoutACorrectionAndATurnLeftOut() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "ar", "come back correction: none reason=passesWithoutIt shift=0.033 m (x=0.019 y=0.009 z=0.026) turn=0.00 degrees wallSamples=84 residual=0.015 m settleSamples=473"),
            line(5, "ar", "position check estimate: turn=0.00 degrees turnError=0.16 degrees residual=0.015 m wallSamples=84 perDirection=54,30 facingsLeftOut=0 turn left out: measured 2.26 degrees, its error over 0.15 degrees; facing=246 signedMedian=+0.010 m samples=54"),
            line(9, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(visit.correction, "none")
        XCTAssertEqual(visit.correctionReason, "passesWithoutIt")
        XCTAssertEqual(visit.shiftMeters, 0.033)
        XCTAssertEqual(visit.turnDegrees, 0)
        XCTAssertEqual(visit.turnLeftOutDegrees, 2.26)
    }

    func testACorrectionTakenBackSaysSo() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "ar", "come back correction: applied shift=0.111 m (x=0.080 y=-0.032 z=0.071) turn=-0.94 degrees wallSamples=195 residual=0.013 m settleSamples=475"),
            line(15, "ar", "come back correction taken back, not confirmed in 10.1 s since it was applied; the check goes on as before, with its full time"),
            line(20, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(visit.correction, "applied, taken back")
        XCTAssertEqual(visit.shiftMeters, 0.111)
        XCTAssertEqual(visit.turnDegrees, -0.94)
    }

    func testTheEstimateGivesTheShiftAndTurnWhenNoCorrectionLineDoes() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "ar", "come back correction: none reason=cannotTell wallsOfOneDirectionOnly settleSamples=453"),
            line(5, "ar", "position check passed: 561 depth samples, 0 anchor samples, verdict=aligned reason=none walls=213/257 directions=2"),
            line(5, "ar", "position check estimate: turn=1.58 degrees turnError=0.07 degrees origin=(-0.007 0.045 -0.011) middle=(1.0 0.4 2.0) residual=0.012 m"),
            line(9, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(try XCTUnwrap(visit.shiftMeters), 0.04685, accuracy: 0.0001)
        XCTAssertEqual(visit.turnDegrees, 1.58)
        XCTAssertTrue(visit.shiftFromEstimate)
        XCTAssertEqual(visit.correction, "none")
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(title: "Build 1", visits: [visit], previous: nil, rooms: &rooms)
        XCTAssertTrue(card.contains("4.7 cm measured, not applied"))
        XCTAssertTrue(card.contains("1.58 degrees measured, not applied"))
    }

    func testAnUnmeasuredEstimateGivesNothing() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "ar", "come back correction: none reason=cannotTell samplesDoNotAgree settleSamples=400"),
            line(5, "ar", "position check estimate: unmeasured (samplesDoNotAgree); facing=3 signedMedian=-0.020 m samples=40; facing=183 signedMedian=+0.030 m samples=30"),
            line(9, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertNil(visit.shiftMeters)
        XCTAssertNil(visit.turnDegrees)
        XCTAssertFalse(visit.shiftFromEstimate)
    }

    func testAShiftFromTheCorrectionLineWinsOverTheEstimate() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "ar", "come back correction: applied shift=0.077 m (x=0.076 y=-0.005 z=-0.014) turn=-0.07 degrees wallSamples=195"),
            line(5, "ar", "position check estimate: turn=0.50 degrees turnError=0.07 degrees origin=(0.100 0.100 0.100) residual=0.012 m"),
            line(9, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(visit.shiftMeters, 0.077)
        XCTAssertEqual(visit.turnDegrees, -0.07)
        XCTAssertFalse(visit.shiftFromEstimate)
    }

    func testAHugeNumberNeverStopsTheScorer() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "ar", "position check passed: 1 depth samples, verdict=aligned reason=none walls=1/1 directions=99999999999999999999"),
            line(5, "ar", "position check direction facing=99999999999999999999 samples=1"),
            line(5, "ar", "position check direction facing=90 samples=1"),
            line(6, "sensor", "visit score: build=99999999999999999999999 spotError=0.10m"),
            line(9, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertNil(visit.check?.directions)
        XCTAssertEqual(visit.check?.facings, [90])
        XCTAssertNil(visit.build)
    }

    func testTheAimMovingFarCountsAsAGhostMove() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            heights(1.0, base: "0.040", at: "atTheAim"),
            heights(1.5, base: "0.730", at: "atTheAim"),
            heights(2.0, base: "0.750", at: "atTheAim"),
            heights(2.5, base: "0.950", at: "atTheSpot"),
            line(9, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        // Floor to a chair (69 cm) is a move, 2 cm is not, and the switch to the spot is one.
        XCTAssertEqual(visit.ghostMoves, 2)
        XCTAssertEqual(visit.ghostMostIn10Seconds, 2)
    }

    func testLightComesOnlyFromThisVisitsFrames() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true [isRunning=false frameAge=11.69s tracking=relocalizing light=1220 points=212]"),
            line(0.1, "annotate", "camera view made [isRunning=true frameAge=11.73s tracking=relocalizing light=1300]"),
            line(1.0, "annotate", "camera view tick=1 drawn=60 [isRunning=true frameAge=0.05s tracking=initializing light=900]"),
            line(2.0, "annotate", "come back: found after 1.9 s sessionSeconds=2.0 light=950 from=lookingAround"),
            line(3.0, "annotate", "camera view tick=2 [isRunning=true frameAge=nones tracking=noFrame light=400]"),
            line(9, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(visit.lightLowest, 900)
        XCTAssertEqual(visit.lightHighest, 950)
    }

    func testAScanEndsAVisitThatNeverClosed() throws {
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "ar", "beginRoom room=\(roomTwo) generation=2"),
            line(6, "scan", "phase starting"),
            line(60, "ar", "endRoom room=\(roomTwo)"),
        ]
        let visits = score(lines)
        XCTAssertEqual(visits.count, 1)
        XCTAssertFalse(visits[0].isComplete, "the scan's endRoom doesn't close the visit")
        XCTAssertNil(visits[0].roomID, "the scan's room is not the visit's")
    }

    func testALaterCheckThatMeasuredNothingClearsTheEstimate() throws {
        // Review 2, M2: the card follows the last check.
        let lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "ar", "come back correction: none reason=cannotTell wallsOfOneDirectionOnly settleSamples=400"),
            line(5, "ar", "position check passed: 300 depth samples, verdict=aligned reason=none walls=80/100 directions=2"),
            line(5, "ar", "position check estimate: turn=1.20 degrees turnError=0.07 degrees origin=(0.030 0.000 0.040) residual=0.012 m"),
            line(20, "ar", "come back correction: none reason=cannotTell samplesDoNotAgree settleSamples=380"),
            line(20, "ar", "position check passed: 310 depth samples, verdict=aligned reason=none walls=82/100 directions=3"),
            line(20, "ar", "position check estimate: unmeasured (samplesDoNotAgree); facing=3 signedMedian=-0.020 m samples=40"),
            line(29, "annotate", "close"),
        ]
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertNil(visit.shiftMeters)
        XCTAssertNil(visit.turnDegrees)
        XCTAssertFalse(visit.shiftFromEstimate)
        XCTAssertEqual(visit.checksRun, 2)
    }

    func testTheCopyIsKeptAndTheVisitStaysUnderItsBuild() throws {
        var lines = flickerVisit(room: roomOne)
        lines.insert(line(30.0, "sensor", "visit score: build=103 copy=dev found=4.2s"), at: lines.count - 1)
        let visit = try XCTUnwrap(score(lines).first)
        XCTAssertEqual(visit.build, 103)
        XCTAssertEqual(visit.copy, "dev")
        XCTAssertEqual(VisitScorer.summaryValues("visit score: build=103 copy=release")["copy"], "release")
        XCTAssertNil(VisitScorer.summaryValues("visit score: build=103 copy=Kitchen")["copy"], "only dev or release")
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(title: "Build 103", visits: [visit], previous: nil, rooms: &rooms)
        XCTAssertTrue(card.contains("| Room A | 1 | come back | dev | closed |"), card)
    }

    func testTheLaunchLinesReleaseBuildNamesTheBuildNeverItsOwnBuild() {
        let devLaunch = [
            line(0, "app", "launch version=0.2.0 build=1 releaseBuild=103 device=iPad"),
            line(1, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "annotate", "close"),
        ]
        XCTAssertEqual(score(devLaunch).first?.build, 103)
        let noRelease = [
            line(0, "app", "launch version=0.1.0 build=1 device=iPad"),
            line(1, "annotate", "prepare roomActive=false comesBack=true"),
            line(5, "annotate", "close"),
        ]
        XCTAssertNil(score(noRelease).first?.build, "a dev copy's build=1 is not build 1")
        // The visit score line's build wins over the launch line's.
        let both = devLaunch.dropLast() + [line(5, "annotate", "close"), line(5, "sensor", "visit score: build=104")]
        XCTAssertEqual(score(Array(both)).first?.build, 104)
    }
}
