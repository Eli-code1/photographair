import XCTest
@testable import IndoorAirMapperCore

/// Task 126, review 2: which visit goes on which card, and in what order the cards come. Made-up folders and logs.
final class VisitLogCardsTests: XCTestCase {
    private func line(_ second: Int, _ category: String, _ message: String) -> String {
        String(format: "2026-01-01T10:%02d:%02d.000Z", second / 60, second % 60) + " | \(category) | \(message)"
    }

    /// A log with one closed come back visit in a made-up room, and its visit score line when a build is given.
    private func log(_ name: String, room: String = "AAAA1111-0000-4000-8000-000000000001", build: Int? = nil, closed: Bool = true) -> VisitLogCards.Log {
        var lines = [
            line(0, "app", "launch version=0.1.0 build=1"),
            line(1, "annotate", "prepare roomActive=false comesBack=true"),
            line(2, "ar", "come back: start from the saved map room=\(room)"),
        ]
        if closed {
            lines.append(line(9, "annotate", "close"))
            if let build { lines.append(line(9, "sensor", "visit score: build=\(build) spotError=0.10m")) }
            lines.append(line(9, "ar", "endRoom room=\(room)"))
        }
        return VisitLogCards.Log(name: name, text: lines.joined(separator: "\n"))
    }

    func testTheCardsKeepTheOrderOfTheListNotOfTheNames() {
        let cards = VisitLogCards.cards([
            VisitLogCards.Folder(name: "old", logs: [log("flight-1.log")]),
            VisitLogCards.Folder(name: "new", logs: [log("flight-2.log")]),
            VisitLogCards.Folder(name: "b100", logs: [log("flight-3.log")]),
            VisitLogCards.Folder(name: "b99", logs: [log("flight-4.log")]),
        ])
        XCTAssertEqual(cards.map(\.title), ["Logs in old", "Logs in new", "Logs in b100", "Logs in b99"])
        XCTAssertEqual(cards.map(\.visits.count), [1, 1, 1, 1])
    }

    func testTwoFoldersWithTheSameNameStayTwoCards() {
        let cards = VisitLogCards.cards([
            VisitLogCards.Folder(name: "logs", logs: [log("flight-1.log")]),
            VisitLogCards.Folder(name: "logs", logs: [log("flight-2.log"), log("flight-3.log")]),
        ])
        XCTAssertEqual(cards.count, 2)
        XCTAssertEqual(cards.map(\.visits.count), [1, 2])
    }

    func testALogPulledTwiceCountsOnceForTheEarliestFolderFromItsLongestCopy() {
        let cards = VisitLogCards.cards([
            VisitLogCards.Folder(name: "b99", logs: [log("flight-1.log", closed: false)]),
            VisitLogCards.Folder(name: "b100", logs: [log("flight-1.log"), log("flight-2.log")]),
        ])
        XCTAssertEqual(cards[0].visits.count, 1)
        XCTAssertEqual(cards[0].visits.first?.isComplete, true, "the longer copy holds the visit's end")
        XCTAssertEqual(cards[1].visits.count, 1)
        XCTAssertTrue(cards[0].notes.contains("Logs read: 1."))
        XCTAssertTrue(cards[0].notes.contains { $0.hasPrefix("Logs also pulled with a later build") })
    }

    func testAVisitGoesToTheBuildItsVisitScoreLineNames() {
        let cards = VisitLogCards.cards([
            VisitLogCards.Folder(name: "b101diag", logs: [log("flight-1.log")]),
            VisitLogCards.Folder(name: "b102diag", logs: [log("flight-2.log", build: 101), log("flight-3.log", build: 102)]),
        ])
        XCTAssertEqual(cards.map(\.title), ["Logs in b101diag", "Logs in b102diag"])
        XCTAssertEqual(cards.map(\.visits.count), [2, 1])
        XCTAssertTrue(cards[1].notes.contains("Visits moved to build 101, which their visit score line names: 1."))
    }

    func testABuildWithNoFolderGetsACardAfterTheNearestLowerFolder() {
        let cards = VisitLogCards.cards([
            VisitLogCards.Folder(name: "b102", logs: [log("flight-1.log", build: 103)]),
            VisitLogCards.Folder(name: "b100", logs: [log("flight-2.log", build: 101)]),
            VisitLogCards.Folder(name: "tonight", logs: [log("flight-3.log", build: 50)]),
        ])
        XCTAssertEqual(cards.map(\.title), [
            "Logs in b102", "Build 103, named by its score lines",
            "Logs in b100", "Build 101, named by its score lines",
            "Logs in tonight", "Build 50, named by its score lines",
        ])
        XCTAssertEqual(cards.map(\.visits.count), [0, 1, 0, 1, 0, 1])
    }

    func testAScanGoesToTheBuildItsVentScoreLineNames() {
        let scanLog = VisitLogCards.Log(name: "flight-9.log", text: [
            line(0, "app", "launch version=0.1.0 build=1"),
            line(1, "ar", "beginRoom room=AAAA1111-0000-4000-8000-000000000001 generation=1"),
            line(50, "hvac", "vent score: build=101 ended=finished shown=4 kept=2"),
            line(51, "hvac", "vent score: ended=finished shown=6 kept=6"),
            line(60, "hvac", "vent score: build=104 ended=cancelled shown=1 kept=0"),
        ].joined(separator: "\n"))
        let cards = VisitLogCards.cards([
            VisitLogCards.Folder(name: "b101", logs: []),
            VisitLogCards.Folder(name: "b102", logs: [scanLog]),
        ])
        XCTAssertEqual(cards.map(\.title), ["Logs in b101", "Logs in b102", "Build 104, named by its score lines"])
        XCTAssertEqual(cards.map { $0.scans.map(\.shown) }, [[4], [6], [1]])
        XCTAssertTrue(cards[1].notes.contains("Scans moved to build 101, which their vent score line names: 1."))
    }
}
