import XCTest
@testable import IndoorAirMapperCore

/// Task b85: how far along the reading of the sensor's log is. The download fetches each of
/// the parameters in turn, so the fraction is what has arrived over the total times the
/// number of parameters.
final class CO2LogProgressTests: XCTestCase {
    func testNothingReceivedIsZero() {
        let progress = CO2LogProgress(received: 0, total: 5040, parameters: 4)
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertTrue(progress.isKnown)
        XCTAssertEqual(progress.line, "Reading the sensor's log: 0 percent")
    }

    func testHalfwayThroughTheSecondParameterIsThreeEighths() {
        let progress = CO2LogProgress(received: 5040 + 2520, total: 5040, parameters: 4)
        XCTAssertEqual(progress.fraction, 0.375, accuracy: 0.0001)
        XCTAssertEqual(progress.line, "Reading the sensor's log: 38 percent")
    }

    func testEverythingReceivedIsOne() {
        let progress = CO2LogProgress(received: 5040 * 4, total: 5040, parameters: 4)
        XCTAssertEqual(progress.fraction, 1)
        XCTAssertEqual(progress.line, "Reading the sensor's log: 100 percent")
    }

    func testMoreReceivedThanTheTotalStopsAtOne() {
        let progress = CO2LogProgress(received: 99_999, total: 5040, parameters: 4)
        XCTAssertEqual(progress.fraction, 1)
    }

    func testATotalOfZeroIsNotKnownAndShowsTheOldLine() {
        let progress = CO2LogProgress(received: 0, total: 0, parameters: 4)
        XCTAssertEqual(progress.fraction, 0)
        XCTAssertFalse(progress.isKnown)
        XCTAssertEqual(progress.line, CO2SessionText.readingTheLog)
        XCTAssertEqual(CO2LogProgress.starting.line, CO2SessionText.readingTheLog)
    }

    func testNegativeNumbersAreNotAFraction() {
        XCTAssertEqual(CO2LogProgress(received: -5, total: 100, parameters: 4).fraction, 0)
        XCTAssertFalse(CO2LogProgress(received: 5, total: 100, parameters: 0).isKnown)
    }

    func testTheWordsAreCalmAndPlain() {
        let texts = [CO2LogProgress(received: 640, total: 400, parameters: 4).line, CO2LogProgress.starting.line]
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"))
            for word in ["tracking", "frame", "coordinate", "relocalize", "features"] {
                XCTAssertFalse(text.lowercased().contains(word))
            }
            XCTAssertTrue(CO2SessionText.allTexts.contains(text), text)
        }
    }

    func testTheHistoryCountsWhatArrivedAcrossTheParameters() {
        var history = AranetHistory(totalReadings: 10, intervalSeconds: 60, ageSeconds: 5)
        XCTAssertEqual(CO2LogProgress(history).fraction, 0)
        history.add(AranetHistoryChunk(parameter: .co2, intervalSeconds: nil, totalReadings: nil, ageSeconds: nil, start: 1, values: Array(repeating: 600, count: 10)))
        XCTAssertEqual(CO2LogProgress(history).fraction, 0.25, accuracy: 0.0001)
    }
}
