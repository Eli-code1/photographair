import XCTest
@testable import IndoorAirMapperCore

/// Task 84a: the Swift port reproduces what the real CAiMIRA package computes, case by case
/// (Fixtures/caimira, written by Scripts/caimira-oracle/make_fixtures.py).
///
/// Three layers per case. The deterministic twin (CAiMIRA's fixed presets) to 1e-6 relative. The recorded
/// samples (a hundred of CAiMIRA's own draws and the numbers they give) to 1e-6 relative, which checks the
/// vectorised arithmetic and the Monte Carlo integration over the droplet diameters with no random generator in
/// the way. And a seeded Swift Monte Carlo run against a million-sample reference, within the tolerance the
/// fixture states per quantity: at least CAiMIRA's own 5 percent (tests/test_monte_carlo_full_models.py), or
/// four standard deviations of the mean at the test sample size plus four of the reference where the viral load's
/// heavy tail makes the mean wider than that (the emission rate and the concentration).
final class CaimiraFixtureTests: XCTestCase {
    private static let deterministicTolerance = 1e-6

    func testTheFixturesComeFromTheCheckedVersion() throws {
        for fixture in try CaimiraFixture.loadAll() {
            XCTAssertEqual(fixture.caimiraVersion, "4.19.0", fixture.name)
            XCTAssertEqual(fixture.inputs.times.count, 12, "\(fixture.name): a dozen time points")
        }
    }

    func testTheDeterministicTwinMatchesCaimira() throws {
        for fixture in try CaimiraFixture.loadAll() {
            let model = try CaimiraFixtureBuilder.deterministicModel(fixture)
            let ours = try CaimiraFixtureBuilder.evaluate(model, times: fixture.inputs.times)
            assertOutputs(ours, match: fixture.deterministic, relative: Self.deterministicTolerance, "\(fixture.name) deterministic")
        }
    }

    func testTheRecordedSamplesMatchCaimira() throws {
        for fixture in try CaimiraFixture.loadAll() {
            let model = try CaimiraFixtureBuilder.recordedSamplesModel(fixture)
            let recorded = fixture.recordedSamples
            XCTAssertEqual(model.concentrationModels[0].infected.particle.diameter?.count, recorded.sampleSize, fixture.name)
            let ours = try CaimiraFixtureBuilder.evaluate(model, times: fixture.inputs.times)
            assertOutputs(ours, match: recorded.outputs, relative: Self.deterministicTolerance, "\(fixture.name) recorded samples")
            assertClose(model.individualInfectionProbability().values, recorded.infectionProbabilityPerSample,
                        relative: Self.deterministicTolerance, "\(fixture.name) probability per sample")
            assertClose(model.depositedExposure().values, recorded.depositedExposurePerSample,
                        relative: Self.deterministicTolerance, "\(fixture.name) dose per sample")
        }
    }

    func testASeededMonteCarloRunLandsOnTheReference() throws {
        for fixture in try CaimiraFixture.loadAll() {
            var generator = Caimira.SeededGenerator(seed: UInt64(fixture.monteCarlo.seed))
            let model = try CaimiraFixtureBuilder.monteCarloModel(fixture).build(fixture.monteCarlo.testSampleSize, using: &generator)
            let ours = try CaimiraFixtureBuilder.evaluate(model, times: fixture.inputs.times)
            let reference = fixture.monteCarlo.outputs
            let tolerance = fixture.monteCarlo.relativeTolerance
            func tol(_ key: String) -> Double {
                let value = tolerance[key] ?? 0.05
                XCTAssertGreaterThanOrEqual(value, 0.05, "\(fixture.name) \(key): never tighter than CAiMIRA's own 5 percent")
                return value
            }
            let name = "\(fixture.name) Monte Carlo"
            // The deterministic parts of the Monte Carlo model are exact.
            XCTAssertEqual(ours.stateChangeTimes, reference.stateChangeTimes, "\(name) state changes")
            assertClose(ours.airExchange, reference.airExchange, relative: Self.deterministicTolerance, "\(name) air exchange")
            // The sampled parts land within the stated spread.
            assertClose(ours.removalRate, reference.removalRate, relative: tol("removalRate"), "\(name) removal rate")
            assertClose(ours.concentration, reference.concentration, relative: tol("concentration"), absolute: 1e-9, "\(name) concentration")
            assertClose(ours.cumulativeDose, reference.cumulativeDose, relative: tol("cumulativeDose"), absolute: 1e-9, "\(name) cumulative dose")
            assertClose(ours.probability, reference.probability, relative: tol("probability"), absolute: 1e-9, "\(name) probability over time")
            assertClose(ours.emissionRatePerPerson, reference.emissionRatePerPerson, relative: tol("emissionRatePerPerson"), "\(name) emission rate")
            assertClose(ours.depositedExposure, reference.depositedExposure, relative: tol("depositedExposure"), "\(name) dose")
            assertClose(ours.infectionProbability, reference.infectionProbability, relative: tol("infectionProbability"), "\(name) probability")
            assertClose(ours.expectedNewCases, reference.expectedNewCases, relative: tol("expectedNewCases"), "\(name) new cases")
            if let expected = reference.reproductionNumber {
                assertClose(try XCTUnwrap(ours.reproductionNumber), expected, relative: tol("reproductionNumber"), "\(name) reproduction number")
            }
            if let expected = reference.totalProbabilityRule {
                assertClose(try XCTUnwrap(ours.totalProbabilityRule), expected, relative: tol("totalProbabilityRule"), absolute: 1e-9, "\(name) total probability rule")
            }
        }
    }

    /// CAiMIRA 4.19.0 cannot answer two things for a varying infected number: the total probability rule is
    /// not implemented, and the reproduction number fails inside its nested replace. The fixture has null
    /// there. The port throws for the first and computes the second as the code intends (one infected over
    /// the same presence).
    func testTheVaryingOccupancyCaseAnswersWhatCaimiraCannot() throws {
        let fixture = try XCTUnwrap(try CaimiraFixture.loadAll().first { $0.name == "varying-temperature-and-occupancy" })
        XCTAssertNil(fixture.deterministic.reproductionNumber)
        XCTAssertNil(fixture.deterministic.totalProbabilityRule)
        let model = try CaimiraFixtureBuilder.deterministicModel(fixture)
        XCTAssertThrowsError(try model.totalProbabilityRule())
        let reproduction = try model.reproductionNumber().mean
        // One infected present 9 to 12 and 13 to 17 gives fewer cases than two in the morning and one later.
        XCTAssertGreaterThan(reproduction, 0)
        XCTAssertLessThan(reproduction, model.expectedNewCases().mean)
    }

    private func assertOutputs(_ ours: CaimiraFixture.Outputs, match expected: CaimiraFixture.Outputs, relative: Double, _ name: String) {
        XCTAssertEqual(ours.stateChangeTimes, expected.stateChangeTimes, "\(name) state changes")
        assertClose(ours.airExchange, expected.airExchange, relative: relative, "\(name) air exchange")
        assertClose(ours.removalRate, expected.removalRate, relative: relative, "\(name) removal rate")
        assertClose(ours.concentration, expected.concentration, relative: relative, "\(name) concentration")
        assertClose(ours.cumulativeDose, expected.cumulativeDose, relative: relative, "\(name) cumulative dose")
        assertClose(ours.probability, expected.probability, relative: relative, "\(name) probability over time")
        assertClose(ours.emissionRatePerPerson, expected.emissionRatePerPerson, relative: relative, "\(name) emission rate")
        assertClose(ours.depositedExposure, expected.depositedExposure, relative: relative, "\(name) dose")
        assertClose(ours.infectionProbability, expected.infectionProbability, relative: relative, "\(name) probability")
        assertClose(ours.expectedNewCases, expected.expectedNewCases, relative: relative, "\(name) new cases")
        if let value = expected.reproductionNumber {
            assertClose(ours.reproductionNumber ?? .nan, value, relative: relative, "\(name) reproduction number")
        }
        if let value = expected.totalProbabilityRule {
            assertClose(ours.totalProbabilityRule ?? .nan, value, relative: relative, "\(name) total probability rule")
        }
    }
}
