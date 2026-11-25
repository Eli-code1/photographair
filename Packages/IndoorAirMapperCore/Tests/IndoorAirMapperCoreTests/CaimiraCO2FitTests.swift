import XCTest
@testable import IndoorAirMapperCore

/// The CO2 fit against the real caimira package: Fixtures/caimira-co2, from
/// Scripts/caimira-oracle/make_co2_fixtures.py. Every curve in them is made up.
final class CaimiraCO2FitTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Truth: Decodable { var exhalationRate: Double; var airChanges: [Double]; var clean: [Double] }
        struct Fit: Decodable {
            var exhalationRate: Double
            var airChanges: [Double]
            var litersPerSecond: [Double]
            var predicted: [Double]
            var misfit: Double
        }
        var name: String
        var volume: Double
        var occupancyTimes: [Double]
        var people: [Int]
        var ventilationTimes: [Double]
        var times: [Double]
        var measured: [Double]
        var truth: Truth
        var fit: Fit
    }

    private func fixtures() throws -> [Fixture] {
        let folder = try XCTUnwrap(Bundle.module.url(forResource: "caimira-co2", withExtension: nil, subdirectory: "Fixtures"))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let found = try files.filter { $0.pathExtension == "json" }.map {
            try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: $0))
        }
        XCTAssertEqual(found.count, 8)
        return found
    }

    private func model(_ f: Fixture, measured: [Double]? = nil) throws -> Caimira.CO2DataModel {
        try Caimira.CO2DataModel(
            volume: f.volume,
            occupancy: Caimira.IntPiecewiseConstant(transitionTimes: f.occupancyTimes, values: f.people),
            ventilationTransitionTimes: f.ventilationTimes,
            times: f.times,
            concentrations: measured ?? f.measured)
    }

    /// The curve itself: the same numbers as CAiMIRA from the same exhalation and air changes.
    func testTheCurveMatchesCAiMIRA() throws {
        for f in try fixtures() {
            let curve = try model(f).predicted(exhalationRate: f.truth.exhalationRate, airChanges: f.truth.airChanges)
            // Audit TEST-10: `zip` stops at the shorter list, so the lengths are checked first (an empty curve passed).
            XCTAssertEqual(curve.count, f.truth.clean.count, f.name)
            XCTAssertFalse(curve.isEmpty, f.name)
            for (ours, theirs) in zip(curve, f.truth.clean) {
                XCTAssertEqual(ours, theirs, accuracy: abs(theirs) * 1e-9, f.name)
            }
        }
    }

    /// The fit: the same answer as CAiMIRA's own, and no worse a match to the readings.
    func testTheFitMatchesCAiMIRA() throws {
        for f in try fixtures() {
            let fit = try model(f).fit()
            XCTAssertEqual(fit.exhalationRate, f.fit.exhalationRate, accuracy: f.fit.exhalationRate * 0.01, f.name)
            XCTAssertEqual(fit.airChanges.count, f.fit.airChanges.count, f.name)
            for (ours, theirs) in zip(fit.airChanges, f.fit.airChanges) {
                XCTAssertEqual(ours, theirs, accuracy: theirs * 0.01, f.name)
            }
            XCTAssertFalse(fit.airChanges.isEmpty, f.name)
            XCTAssertEqual(fit.litersPerSecond.count, f.fit.litersPerSecond.count, f.name)
            for (ours, theirs) in zip(fit.litersPerSecond, f.fit.litersPerSecond) {
                XCTAssertEqual(ours, theirs, accuracy: theirs * 0.01, f.name)
            }
            XCTAssertLessThanOrEqual(fit.misfit, f.fit.misfit * 1.001, f.name)
        }
    }

    func testTheFitNeedsMatchingReadingsAndSomeoneInTheRoom() throws {
        let people = try Caimira.IntPiecewiseConstant(transitionTimes: [0, 1], values: [1])
        XCTAssertThrowsError(try Caimira.CO2DataModel(volume: 50, occupancy: people, ventilationTransitionTimes: [0, 1],
                                                      times: [0, 1], concentrations: [500]))
        XCTAssertThrowsError(try Caimira.CO2DataModel(volume: 50, occupancy: people, ventilationTransitionTimes: [0, 1],
                                                      times: [0], concentrations: [500]))
        let nobody = try Caimira.IntPiecewiseConstant(transitionTimes: [0, 1], values: [0])
        XCTAssertThrowsError(try Caimira.CO2DataModel(volume: 50, occupancy: nobody, ventilationTransitionTimes: [0, 1],
                                                      times: [0, 1], concentrations: [500, 500]))
    }
}
