import XCTest
@testable import IndoorAirMapperCore

/// Task b101: a PUT the lab answered 401 or 403, under today's key (it may look, PROPFIND) and under
/// an add-only key (the Submitter role: it may not look). The rule decides from the run, never from
/// one file alone.
final class RefusedPutRuleTests: XCTestCase {
    private func run(taken: Int) -> PutRun {
        var run = PutRun()
        for _ in 0..<taken { run.took() }
        return run
    }

    /// Fix round: only 401 and 403 mean "the key may not look"; any other answer is server trouble.
    func testTheLooksAnswerInFourWords() {
        XCTAssertEqual(PropfindAnswer(status: 207), .there)
        XCTAssertEqual(PropfindAnswer(status: 200), .there)
        XCTAssertEqual(PropfindAnswer(status: 404), .notThere)
        XCTAssertEqual(PropfindAnswer(status: 403), .notAnswered(status: 403))
        XCTAssertEqual(PropfindAnswer(status: 401), .notAnswered(status: 401))
        for status in [500, 502, 503, 302, 0] {
            XCTAssertEqual(PropfindAnswer(status: status), .unclear(status: status))
        }
    }

    /// Fix round: only 200, 201, 204 and 412 show the key can add. A 409 (a missing folder) or a 405
    /// (a refused method) is still done for its own file, but proves nothing about the key.
    func testOnlyACreatedAnswerOrA412CountsAsTaken() {
        var run = PutRun()
        for status in [409, 405, 400, 500] { run.answered(status: status) }
        XCTAssertEqual(run.taken, 0)
        for status in [200, 201, 204, 412] { run.answered(status: status) }
        XCTAssertEqual(run.taken, 4)
    }

    /// Fix round: a look the server couldn't answer (500, 503) stops as before, whatever the run took.
    func testALookTheServerCouldNotAnswerStopsAsBefore() {
        for status in [500, 503] {
            for taken in [0, 2] {
                var run = run(taken: taken)
                XCTAssertEqual(run.refused(status: 403, conditional: true, look: .unclear(status: status)), .keyNotAccepted(status: 403))
                XCTAssertEqual(run.countedAsThere, 0)
                XCTAssertEqual(run.setAside, 0)
            }
        }
    }

    /// Today's key: the look decides, as before, whatever the run took.
    func testTodaysKeyTheLookDecides() {
        for taken in [0, 3] {
            var there = run(taken: taken)
            XCTAssertEqual(there.refused(status: 403, conditional: true, look: .there), .alreadyThere)
            var notThere = run(taken: taken)
            XCTAssertEqual(notThere.refused(status: 403, conditional: true, look: .notThere), .keyNotAccepted(status: 403), "the file is not there, so the key was refused")
        }
    }

    /// The add-only key: the look is refused, so the run decides.
    func testAnAddOnlyKeyAfterATakenPutCountsA403AsThere() {
        for look in [PropfindAnswer.notAnswered(status: 403), .notAnswered(status: 401)] {
            var run = run(taken: 1)
            XCTAssertEqual(run.refused(status: 403, conditional: true, look: look), .countedAsThere)
            XCTAssertEqual(run.countedAsThere, 1)
            XCTAssertEqual(run.setAside, 0)
        }
    }

    func testAnAddOnlyKeyBeforeAnyTakenPutSetsTheFileAside() {
        var run = PutRun()
        XCTAssertEqual(run.refused(status: 403, conditional: true, look: .notAnswered(status: 403)), .setAside)
        XCTAssertEqual(run.setAside, 1)
        XCTAssertEqual(run.countedAsThere, 0)
        run.took()
        XCTAssertEqual(run.refused(status: 403, conditional: true, look: .notAnswered(status: 403)), .countedAsThere, "once a PUT of this run went, a 403 means the lab holds the file")
    }

    /// Only a PUT that can never replace (`If-None-Match: *`) tells "the name is taken" by its 403.
    func testA403WithoutTheConditionIsNeverThere() {
        var run = run(taken: 2)
        XCTAssertEqual(run.refused(status: 403, conditional: false, look: .notAnswered(status: 403)), .keyNotAccepted(status: 403))
    }

    /// A 401 is a wrong or expired key, never "already there", whatever the run took or the look said.
    func testA401IsAlwaysTheKeyNotAccepted() {
        for look in [PropfindAnswer.there, .notThere, .notAnswered(status: 403), .unclear(status: 500), nil] {
            var run = run(taken: 5)
            XCTAssertEqual(run.refused(status: 401, conditional: true, look: look), .keyNotAccepted(status: 401))
            XCTAssertEqual(run.countedAsThere, 0)
        }
    }

    /// The end of a run: nothing taken and something set aside means the key was not accepted.
    func testTheEndOfTheRun() {
        XCTAssertFalse(PutRun().keyNotAccepted, "nothing sent at all is no sign of a bad key")
        var refusedOnly = PutRun()
        _ = refusedOnly.refused(status: 403, conditional: true, look: .notAnswered(status: 403))
        _ = refusedOnly.refused(status: 403, conditional: true, look: .notAnswered(status: 403))
        XCTAssertTrue(refusedOnly.keyNotAccepted)
        var someWent = PutRun()
        _ = someWent.refused(status: 403, conditional: true, look: .notAnswered(status: 403))
        someWent.took()
        XCTAssertFalse(someWent.keyNotAccepted)
    }

    /// The flight recorder lines: fixed words and the kind of file, never a path, a room or a project.
    func testTheLinesNameOnlyTheKindOfFile() {
        for kind in SyncFileKind.allCases {
            for line in [PutRun.countedLine(kind: kind), PutRun.setAsideLine(kind: kind)] {
                XCTAssertTrue(line.hasSuffix("kind=\(kind.rawValue)"), line)
                XCTAssertFalse(line.contains("/"), line)
                XCTAssertFalse(line.contains("\u{2014}"), "no em dash")
            }
        }
        XCTAssertFalse(PutRun.keyNotAcceptedLine.contains("/"))
    }
}
