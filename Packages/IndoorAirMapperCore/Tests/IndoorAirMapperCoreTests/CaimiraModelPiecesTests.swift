import XCTest
@testable import IndoorAirMapperCore

/// Task 84a: each piece of the CAiMIRA port on its own, with the numbers CAiMIRA's own tests use
/// (caimira/tests) or the real package gave for the same inputs.
final class CaimiraModelPiecesTests: XCTestCase {
    private let always = Caimira.SpecificInterval([(0, 24)])

    // MARK: Intervals and piecewise values

    func testAPeriodicIntervalRepeatsUntilTheEndOfTheDay() {
        let quarterHourEveryTwoHours = Caimira.PeriodicInterval(period: 120, duration: 15)
        XCTAssertEqual(quarterHourEveryTwoHours.boundaries().count, 12)
        XCTAssertEqual(quarterHourEveryTwoHours.boundaries()[1], Caimira.Bounds(2, 2.25))
        XCTAssertFalse(quarterHourEveryTwoHours.triggered(0))
        XCTAssertTrue(quarterHourEveryTwoHours.triggered(14.0 / 60))
        XCTAssertTrue(quarterHourEveryTwoHours.triggered(15.0 / 60), "closed at the end")
        XCTAssertFalse(quarterHourEveryTwoHours.triggered(16.0 / 60))
        XCTAssertFalse(quarterHourEveryTwoHours.triggered(2), "open at the start")
        XCTAssertTrue(quarterHourEveryTwoHours.triggered(121.0 / 60))
        XCTAssertEqual(Caimira.PeriodicInterval(period: 60, duration: 15, start: 8).boundaries().count, 16)
        XCTAssertEqual(Caimira.PeriodicInterval(period: 120, duration: 0).boundaries(), [])
        XCTAssertEqual(Caimira.PeriodicInterval(period: 120, duration: 120).transitionTimes().count, 13)
    }

    func testAPiecewiseConstantReadsLikeCaimiras() throws {
        let function = try Caimira.PiecewiseConstant(transitionTimes: [0, 8, 16, 24], values: [2, 5, 8])
        let table: [(Double, Double)] = [(10, 5), (20.5, 8), (8, 2), (0, 2), (24, 8), (-1, 2), (25, 8)]
        for (time, expected) in table {
            XCTAssertEqual(function.value(time).scalar, expected, "at \(time)")
        }
        let refined = function.refine(factor: 2)
        XCTAssertEqual(refined.transitionTimes, [0, 4, 8, 12, 16, 20, 24])
        XCTAssertEqual(refined.values.map { $0.scalar! }, [2, 3.5, 5, 6.5, 8, 8])
        XCTAssertEqual(try Caimira.PiecewiseConstant(transitionTimes: [0, 8, 16, 24], values: [0, 1, 0]).interval().boundaries(), [Caimira.Bounds(8, 16)])
        XCTAssertThrowsError(try Caimira.PiecewiseConstant(transitionTimes: [0, 1], values: [0, 0]))
        XCTAssertThrowsError(try Caimira.PiecewiseConstant(transitionTimes: [0, 2, 2], values: [0, 0]))
        XCTAssertThrowsError(try Caimira.PiecewiseConstant(transitionTimes: [2, 0], values: [0, 0]))
        XCTAssertThrowsError(try Caimira.PiecewiseConstant(transitionTimes: [0, 8, 16], values: [Caimira.VectorisedFloat([5, 7]), Caimira.VectorisedFloat([8, 9, 10])]))
    }

    func testAVaryingOccupancyIsZeroOutsideItsTimes() throws {
        let people = try Caimira.IntPiecewiseConstant(transitionTimes: [9, 12, 13, 17], values: [2, 0, 1])
        XCTAssertEqual(people.value(9), 0)
        XCTAssertEqual(people.value(10), 2)
        XCTAssertEqual(people.value(12.5), 0)
        XCTAssertEqual(people.value(17), 1)
        XCTAssertEqual(people.value(17.1), 0)
        XCTAssertEqual(people.interval().boundaries(), [Caimira.Bounds(9, 12), Caimira.Bounds(13, 17)])
    }

    // MARK: Ventilation (caimira/tests/test_known_quantities.py and test_ventilation.py)

    func testASlidingWindowFlowFollowsTheBuoyancyFormula() throws {
        let room = Caimira.Room(volume: Caimira.VectorisedFloat(75), insideTemp: .constant(293))
        let window = Caimira.SlidingWindow(active: Caimira.PeriodicInterval(period: 120, duration: 15), outsideTemp: .constant(283),
                                           windowHeight: Caimira.VectorisedFloat(1.6), openingLength: Caimira.VectorisedFloat(0.6))
        let rate = 6.86347
        let table: [(Double, Double)] = [(0, 0), (14.0 / 60, rate), (15.0 / 60, rate), (16.0 / 60, 0), (119.0 / 60, 0), (2, 0), (121.0 / 60, rate), (4, 0)]
        for (time, expected) in table {
            assertClose(window.airExchange(room: room, time: time).scalar!, expected, relative: 1e-5, "at \(time)")
        }
        let twoWindows = Caimira.SlidingWindow(active: Caimira.SpecificInterval([(0, 4), (5, 9)]), outsideTemp: .constant(283),
                                               windowHeight: Caimira.VectorisedFloat(1.6), openingLength: Caimira.VectorisedFloat(0.6), numberOfWindows: 2)
        let oneWindow = Caimira.SlidingWindow(active: Caimira.SpecificInterval([(0, 4), (5, 9)]), outsideTemp: .constant(283),
                                              windowHeight: Caimira.VectorisedFloat(1.6), openingLength: Caimira.VectorisedFloat(0.6))
        XCTAssertEqual(twoWindows.airExchange(room: room, time: 1).scalar!, 2 * oneWindow.airExchange(room: room, time: 1).scalar!)
        XCTAssertEqual(oneWindow.dischargeCoefficient.scalar, 0.6)
    }

    func testAWindowFollowsTheOutsideTemperatureOverTheDay() throws {
        let outside = try Caimira.PiecewiseConstant(transitionTimes: [0, 10, 24], values: [273.15, 283.15])
        let window = Caimira.SlidingWindow(active: always, outsideTemp: outside, windowHeight: Caimira.VectorisedFloat(1), openingLength: Caimira.VectorisedFloat(0.6))
        let room = Caimira.Room(volume: Caimira.VectorisedFloat(68), insideTemp: .constant(293.15))
        assertClose(window.airExchange(room: room, time: 8).scalar!, 5.3842316, relative: 1e-5, "cold morning")
        assertClose(window.airExchange(room: room, time: 16).scalar!, 3.7393925, relative: 1e-5, "milder afternoon")
        // The inside is taken at least 0.1 K warmer than the outside.
        let warmOutside = Caimira.SlidingWindow(active: always, outsideTemp: .constant(300), windowHeight: Caimira.VectorisedFloat(1), openingLength: Caimira.VectorisedFloat(0.6))
        let expected = (3600 / (3 * 68.0)) * 0.6 * 0.6 * sqrt(9.81 * 0.1 / 300)
        assertClose(warmOutside.airExchange(room: room, time: 8).scalar!, expected, relative: 1e-9, "inverted gradient")
    }

    func testAHingedWindowDischargeCoefficientByWidth() {
        let table: [(Double, Double)] = [(0.5, 0.44468110582174053), (1, 0.38028669002906246), (2, 0.32584218676835636), (4, 0.30696331340066424)]
        for (width, expected) in table {
            let window = Caimira.HingedWindow(active: always, outsideTemp: .constant(283), windowHeight: Caimira.VectorisedFloat(1.6),
                                              openingLength: Caimira.VectorisedFloat(0.6), windowWidth: Caimira.VectorisedFloat(width))
            assertClose(window.dischargeCoefficient.scalar!, expected, relative: 1e-9, "width \(width)")
        }
    }

    func testSeveralVentilationsAddUp() throws {
        for volume in [24.5, 70.0] {
            let room = Caimira.Room(volume: Caimira.VectorisedFloat(volume))
            let vent = Caimira.MultipleVentilation([
                Caimira.HEPAFilter(active: always, flow: Caimira.VectorisedFloat(500)),
                Caimira.HVACMechanical(active: always, flow: Caimira.VectorisedFloat(100)),
                Caimira.AirChange(active: always, airExchangeRate: Caimira.VectorisedFloat(3)),
            ])
            assertClose(vent.airExchange(room: room, time: 10).scalar!, 500 / volume + 100 / volume + 3, relative: 1e-5, "volume \(volume)")
        }
        let hepa = Caimira.HEPAFilter(active: Caimira.PeriodicInterval(period: 120, duration: 15), flow: Caimira.VectorisedFloat(514.74))
        let outside = try Caimira.PiecewiseConstant(transitionTimes: [0, 1, 2.5], values: [273.15, 283.15])
        let window = Caimira.SlidingWindow(active: Caimira.SpecificInterval([(1.0 / 60, 24)]), outsideTemp: outside,
                                           windowHeight: Caimira.VectorisedFloat(1), openingLength: Caimira.VectorisedFloat(0.6))
        let both = Caimira.MultipleVentilation([window, hepa])
        let room = Caimira.Room(volume: Caimira.VectorisedFloat(68), insideTemp: .constant(293.15))
        let hepaRate = 514.74 / 68
        let table: [(Double, Double)] = [(0, 0), (1.0 / 60, hepaRate), (14.0 / 60, hepaRate + 5.3842316), (16.0 / 60, 5.3842316),
                                         (1.5, 3.7393925), (121.0 / 60, hepaRate + 3.7393925), (2.5, 3.7393925)]
        for (time, expected) in table {
            assertClose(both.airExchange(room: room, time: time).scalar!, expected, relative: 1e-5, "at \(time)")
        }
        let expectedTransitions: Set<Double> = [0.0, 1.0 / 60, 0.25, 1.0, 2.0, 2.25, 2.5, 4.0, 4.25, 6.0, 6.25, 8.0, 8.25, 10.0, 10.25,
                                                12.0, 12.25, 14.0, 14.25, 16.0, 16.25, 18.0, 18.25, 20.0, 20.25, 22.0, 22.25, 24.0]
        XCTAssertEqual(both.transitionTimes(room: room), expectedTransitions)
        let custom = Caimira.CustomVentilation(ventilationValue: try Caimira.PiecewiseConstant(transitionTimes: [8, 12, 18], values: [1.5, 0.5]))
        XCTAssertEqual(custom.airExchange(room: room, time: 10).scalar, 1.5)
        XCTAssertEqual(custom.airExchange(room: room, time: 13).scalar, 0.5)
    }

    func testVectorisedVentilationParameters() {
        let room = Caimira.Room(volume: Caimira.VectorisedFloat(50))
        let hvac = Caimira.HVACMechanical(active: Caimira.SpecificInterval([(0, 4), (5, 9)]), flow: Caimira.VectorisedFloat([250, 500]))
        XCTAssertEqual(hvac.airExchange(room: room, time: 0.5).values, [250 / 50, 500 / 50])
        XCTAssertEqual(hvac.airExchange(room: room, time: 4.5).values, [0])
        let twoRooms = Caimira.Room(volume: Caimira.VectorisedFloat([50, 100]))
        XCTAssertEqual(hvac.airExchange(room: twoRooms, time: 0.5).values, [5, 5])
    }

    // MARK: Virus, mask and droplet

    func testTheDabischHalfLifeFromTemperatureAndHumidity() {
        let virus = Caimira.Virus.types["SARS_CoV_2"]!
        assertClose(virus.halflife(humidity: Caimira.VectorisedFloat(0.5), insideTemp: Caimira.VectorisedFloat(293)).scalar!, 0.6008022765790764, relative: 1e-12, "20 C, 50 percent")
        assertClose(virus.decayConstant(humidity: Caimira.VectorisedFloat(0.5), insideTemp: Caimira.VectorisedFloat(293)).scalar!, 1.1537026532367254, relative: 1e-12, "decay")
        XCTAssertEqual(virus.halflife(humidity: Caimira.VectorisedFloat(0.1), insideTemp: Caimira.VectorisedFloat(280)).scalar, 6.43, "cold and dry: the cap")
        assertClose(virus.halflife(humidity: Caimira.VectorisedFloat(0.9), insideTemp: Caimira.VectorisedFloat(303)).scalar!, 0.18439921187557445, relative: 1e-12, "hot and humid")
        XCTAssertEqual(virus.halflife(humidity: Caimira.VectorisedFloat([0.5, 0.1]), insideTemp: Caimira.VectorisedFloat([293, 280])).values[1], 6.43)
        XCTAssertEqual(Caimira.Virus.types["SARS_CoV_2_OMICRON"]?.transmissibilityFactor, 0.2)
        XCTAssertEqual(Caimira.Virus.types.count, 6)
    }

    func testTheMaskOutwardEfficiencyByDropletSize() {
        let table: [(Double, Double, Double)] = [(0.3, 1, 0), (0.7, 0.3, 0.56711 * 0.3), (1, 1, 0.7149), (4, 0.5, 0.8167 * 0.5), (5, 0, 0)]
        for (diameter, factor, expected) in table {
            let mask = Caimira.Mask(etaInhale: Caimira.VectorisedFloat(0.3), factorExhale: factor)
            assertClose(mask.exhaleEfficiency(diameter: Caimira.VectorisedFloat(diameter)).scalar!, expected, relative: 1e-7, absolute: 1e-7, "diameter \(diameter)")
        }
        XCTAssertEqual(Caimira.Mask.types["Cloth"]!.exhaleEfficiency(diameter: Caimira.VectorisedFloat(5)).scalar, 0.35, "a given outward value wins")
        XCTAssertEqual(Caimira.Mask(etaInhale: Caimira.VectorisedFloat([0.3, 0.5])).inhaleEfficiency().values, [0.3, 0.5])
    }

    func testTheDropletSettlesAndDepositsByItsSize() {
        let droplet = Caimira.Particle(diameter: Caimira.VectorisedFloat(1.3844))
        assertClose(droplet.settlingVelocity(evaporationFactor: 0.3).scalar!, 5.188520328192e-06, relative: 1e-9, "settling")
        assertClose(droplet.fractionDeposited(evaporationFactor: 0.3).scalar!, 0.141659547966537, relative: 1e-9, "deposited")
        XCTAssertEqual(Caimira.Particle().settlingVelocity().scalar, 1.88e-4)
        XCTAssertEqual(Caimira.Particle().fractionDeposited().scalar, 0.6)
    }

    // MARK: Expiration and emission

    func testTheAerosolVolumeOfAWayOfBreathing() throws {
        assertClose(Caimira.Expiration.types["Breathing"]!.aerosols(mask: Caimira.Mask.types["Type I"]!).scalar!, 3.688957037205649e-13, relative: 1e-9, "breathing, Type I")
        assertClose(Caimira.Expiration.types["Speaking"]!.aerosols(mask: Caimira.Mask.types["No mask"]!).scalar!, 1.0712661836972278e-10, relative: 1e-9, "speaking, no mask")
        let mask = Caimira.Mask.types["Type I"]!
        let breathing = Caimira.Expiration.types["Breathing"]!
        let singing = Caimira.Expiration.types["Singing"]!
        let blend = try Caimira.MultipleExpiration(expirations: [breathing, singing], weights: [1, 1])
        let expected = (breathing.aerosols(mask: mask).scalar! + singing.aerosols(mask: mask).scalar!) / 2
        assertClose(blend.aerosols(mask: mask).scalar!, expected, relative: 1e-12, "half and half")
        XCTAssertThrowsError(try Caimira.MultipleExpiration(expirations: [breathing, breathing], weights: [1, 2, 3]))
        XCTAssertThrowsError(try Caimira.MultipleExpiration(expirations: [Caimira.Expiration(diameter: Caimira.VectorisedFloat([1, 1])), breathing], weights: [1, 1]))
    }

    func testTheEmissionRateOfOneSeatedPersonBreathing() throws {
        let infected = try Caimira.InfectedPopulation(
            number: .constant(1), presence: always, activity: Caimira.Activity.types["Seated"]!, mask: Caimira.Mask.types["No mask"]!,
            hostImmunity: 0, virus: Caimira.Virus.types["SARS_CoV_2"]!, expiration: Caimira.Expiration.types["Breathing"]!)
        // Viral load 1e9 times 0.51 m3/h times the viable half times 1e6, times the aerosol volume per cm3.
        assertClose(infected.emissionRatePerPersonWhenPresent().scalar!, 354.2611879393847, relative: 1e-9, "virions per hour")
        let masked = try Caimira.InfectedPopulation(
            number: .constant(1), presence: always, activity: Caimira.Activity.types["Light activity"]!, mask: Caimira.Mask.types["Type I"]!,
            hostImmunity: 0.2, virus: Caimira.Virus.types["SARS_CoV_2_DELTA"]!, expiration: Caimira.Expiration.types["Speaking"]!)
        assertClose(masked.emissionRatePerPersonWhenPresent().scalar!, 9818.154573585092, relative: 1e-9, "light activity, speaking, Type I, some immunity")
        let vectorised = try Caimira.InfectedPopulation(
            number: .constant(1), presence: Caimira.SpecificInterval([(8, 17)]), activity: Caimira.Activity(inhalationRate: Caimira.VectorisedFloat(0.51), exhalationRate: Caimira.VectorisedFloat([0.75, 0.81])),
            mask: Caimira.Mask(etaInhale: Caimira.VectorisedFloat(0.3), factorExhale: 0.95), hostImmunity: 0,
            virus: Caimira.Virus(viralLoadInSputum: Caimira.VectorisedFloat([5e8, 1e9]), infectiousDose: Caimira.VectorisedFloat(50), viableToRNARatio: Caimira.VectorisedFloat(0.5), transmissibilityFactor: 1),
            expiration: Caimira.Expiration.types["Breathing"]!)
        XCTAssertEqual(vectorised.emissionRate(time: 10).count, 2)
        XCTAssertEqual(vectorised.emissionRate(time: 7).values, [0])
    }

    func testAKnownEmissionRateIsUsedAsItIs() throws {
        let superspreader = try Caimira.InfectedPopulation(
            number: .constant(1), presence: Caimira.SpecificInterval([(0, 4), (5, 8)]), activity: Caimira.Activity.types["Light activity"]!,
            mask: Caimira.Mask.types["No mask"]!, hostImmunity: 0, virus: Caimira.Virus.types["SARS_CoV_2"]!,
            emission: .knownIndividualEmissionRate(970 * 50))
        let table: [(Double, Double)] = [(0, 0), (1, 48500), (4, 48500), (4.5, 0), (5, 0), (8, 48500), (9, 0)]
        for (time, expected) in table {
            assertClose(superspreader.emissionRate(time: time).scalar!, expected, relative: 1e-12, "at \(time)")
        }
    }

    func testAPopulationNeedsAPresenceOnlyForAConstantNumber() throws {
        XCTAssertThrowsError(try Caimira.Population(number: .constant(3), presence: nil, activity: Caimira.Activity.types["Seated"]!, mask: Caimira.Mask.types["No mask"]!, hostImmunity: 0))
        let counts = try Caimira.IntPiecewiseConstant(transitionTimes: [9, 12], values: [3])
        XCTAssertThrowsError(try Caimira.Population(number: .varying(counts), presence: always, activity: Caimira.Activity.types["Seated"]!, mask: Caimira.Mask.types["No mask"]!, hostImmunity: 0))
        let varying = try Caimira.Population(number: .varying(counts), presence: nil, activity: Caimira.Activity.types["Seated"]!, mask: Caimira.Mask.types["No mask"]!, hostImmunity: 0)
        XCTAssertEqual(varying.peoplePresent(10), 3)
        XCTAssertEqual(varying.peoplePresent(13), 0)
        XCTAssertEqual(varying.presenceInterval().boundaries(), [Caimira.Bounds(9, 12)])
    }

    // MARK: The concentration (caimira/tests/test_known_quantities.py, test_concentration_model.py)

    private func superspreadingModel() throws -> Caimira.ConcentrationModel {
        Caimira.ConcentrationModel(
            room: Caimira.Room(volume: Caimira.VectorisedFloat(75), insideTemp: .constant(293)),
            ventilation: Caimira.AirChange(active: always, airExchangeRate: Caimira.VectorisedFloat(30)),
            infected: try Caimira.InfectedPopulation(
                number: .constant(1), presence: Caimira.SpecificInterval([(0, 4), (5, 8)]), activity: Caimira.Activity.types["Light activity"]!,
                mask: Caimira.Mask.types["No mask"]!, hostImmunity: 0, virus: Caimira.Virus.types["SARS_CoV_2"]!,
                emission: .knownIndividualEmissionRate(970 * 50)),
            evaporationFactor: 0.3)
    }

    func testTheConcentrationOverADayWithASuperspreader() throws {
        let model = try superspreadingModel()
        let expected: [Double] = [0, 2.046096e+01, 3.846725e-13, 2.046096e+01, 7.231966e-27]
        let times: [Double] = [0, 4, 5, 7, 10]
        for (time, value) in zip(times, expected) {
            assertClose(model.concentration(time: time).scalar!, value, relative: 1e-6, absolute: 0, "at \(time)")
        }
        // The curve is smooth: no step bigger than a fifth of the mean between 0.002 hour points.
        let fineTimes = stride(from: 0.0, to: 10, by: 0.002).map { $0 }
        let concentrations = fineTimes.map { model.concentration(time: $0).scalar! }
        let mean = concentrations.reduce(0, +) / Double(concentrations.count)
        let largestStep = zip(concentrations.dropFirst(), concentrations).map { abs($0 - $1) }.max()!
        XCTAssertLessThan(largestStep / mean, 0.2)
    }

    func testTheLastStateChangeBeforeATime() throws {
        let times = Caimira.SpecificInterval([(0.5, 1), (1.1, 2), (2, 3)])
        let model = Caimira.ConcentrationModel(
            room: Caimira.Room(volume: Caimira.VectorisedFloat(75), insideTemp: .constant(293)),
            ventilation: Caimira.AirChange(active: times, airExchangeRate: Caimira.VectorisedFloat(100)),
            infected: try Caimira.InfectedPopulation(
                number: .constant(1), presence: times, activity: Caimira.Activity.types["Seated"]!, mask: Caimira.Mask.types["Type I"]!,
                hostImmunity: 0, virus: Caimira.Virus.types["SARS_CoV_2"]!, expiration: Caimira.Expiration.types["Breathing"]!),
            evaporationFactor: 0.3)
        let table: [(Double, Double)] = [(-15, 0), (0, 0), (0.5, 0), (0.51, 0.5), (1, 0.5), (1.05, 1), (1.1, 1), (1.11, 1.1), (2, 1.1), (2.1, 2), (3, 2), (15, 3)]
        for (time, expected) in table {
            XCTAssertEqual(model.lastStateChange(time: time), expected, "at \(time)")
        }
        XCTAssertEqual(model.firstPresenceTime(), 0.5)
        let whole = model.integratedConcentration(start: 0, stop: 2).scalar!
        let firstHalf = model.integratedConcentration(start: 0, stop: 1).scalar!
        let secondHalf = model.integratedConcentration(start: 1, stop: 2).scalar!
        XCTAssertNotEqual(whole, 0)
        assertClose(whole, firstHalf + secondHalf, relative: 1e-14, "the integral adds up")
        XCTAssertEqual(model.normedConcentrationLimit(time: 10).scalar, 0, "nobody in: the background")
    }

    func testTheVentilationStartupDoesNotChangeTheEarlyConcentration() throws {
        func model(_ duration: Double) throws -> Caimira.ConcentrationModel {
            Caimira.ConcentrationModel(
                room: Caimira.Room(volume: Caimira.VectorisedFloat(75)),
                ventilation: Caimira.HEPAFilter(active: Caimira.PeriodicInterval(period: 120, duration: duration), flow: Caimira.VectorisedFloat(500)),
                infected: try Caimira.InfectedPopulation(
                    number: .constant(1), presence: Caimira.SpecificInterval([(0, 4), (5, 8)]), activity: Caimira.Activity.types["Light activity"]!,
                    mask: Caimira.Mask.types["No mask"]!, hostImmunity: 0, virus: Caimira.Virus.types["SARS_CoV_2"]!,
                    emission: .knownIndividualEmissionRate(970 * 50)),
                evaporationFactor: 0.3)
        }
        XCTAssertEqual(try model(120).concentration(time: 1).scalar, try model(65).concentration(time: 1).scalar)
    }

    // MARK: The exposure (caimira/tests/models/test_exposure_model.py and test_known_quantities.py)

    func testTheDoseIntegralIsAccurate() throws {
        let concentration = Caimira.ConcentrationModel(
            room: Caimira.Room(volume: Caimira.VectorisedFloat(25), insideTemp: .constant(293)),
            ventilation: Caimira.AirChange(active: always, airExchangeRate: Caimira.VectorisedFloat(5)),
            infected: try Caimira.InfectedPopulation(
                number: .constant(1), presence: Caimira.SpecificInterval([(0, 1), (1.01, 1.02), (12, 24)]), activity: Caimira.Activity.types["Seated"]!,
                mask: Caimira.Mask.types["No mask"]!, hostImmunity: 0, virus: Caimira.Virus.types["SARS_CoV_2"]!,
                emission: .knownIndividualEmissionRate(970 * 50)),
            evaporationFactor: 0.3)
        // Expected doses from a trapezoidal integration over 10 000 points per presence interval (CAiMIRA's test).
        let expected: [((Double, Double), Double)] = [((0, 1), 42.63222033436878), ((1, 1.01), 0.485377549596179), ((1.01, 1.02), 0.47058239520823814),
                                                      ((12, 12.01), 0.01622776617499709), ((12, 24), 595.1115223695439), ((0, 24), 645.8401125684933)]
        for (bounds, dose) in expected {
            let exposed = try Caimira.Population(number: .constant(10), presence: Caimira.SpecificInterval([bounds]), activity: Caimira.Activity.types["Standing"]!,
                                                 mask: Caimira.Mask.types["Type I"]!, hostImmunity: 0)
            let model = try Caimira.ExposureModel(concentrationModel: concentration, exposed: exposed)
            assertClose(model.depositedExposure().scalar!, dose, relative: 1e-7, "\(bounds)")
        }
    }

    func testTheReproductionNumberOfTheSuperspreadingEvent() throws {
        let concentration = try superspreadingModel()
        let exposed = try Caimira.Population(number: .constant(1000), presence: concentration.infected.presence, activity: concentration.infected.activity,
                                             mask: concentration.infected.mask, hostImmunity: 0)
        let model = try Caimira.ExposureModel(concentrationModel: concentration, exposed: exposed)
        assertClose(try model.reproductionNumber().scalar!, 771.380385, relative: 1e-7, "R0")
        assertClose(model.expectedNewCases().scalar!, 771.380385, relative: 1e-7, "one infected: the same")
    }

    func testTheExponentialDoseResponse() throws {
        let concentration = try superspreadingModel()
        let exposed = try Caimira.Population(number: .constant(10), presence: always, activity: Caimira.Activity.types["Standing"]!,
                                             mask: Caimira.Mask.types["Type I"]!, hostImmunity: 0.5)
        let model = try Caimira.ExposureModel(concentrationModel: concentration, exposed: exposed)
        // A dose of ID50 / ln 2 (ID63) with no immunity gives 1 - 1/e; half of it reaches the airways at 50 percent immunity.
        let id63 = 50 / log(2.0)
        assertClose(model.infectionProbability(dose: Caimira.VectorisedFloat(id63)).scalar!, (1 - exp(-0.5)) * 100, relative: 1e-12, "half immune")
        let unprotected = try Caimira.Population(number: .constant(10), presence: always, activity: Caimira.Activity.types["Standing"]!,
                                                 mask: Caimira.Mask.types["Type I"]!, hostImmunity: 0)
        let plain = try Caimira.ExposureModel(concentrationModel: concentration, exposed: unprotected)
        assertClose(plain.infectionProbability(dose: Caimira.VectorisedFloat(id63)).scalar!, (1 - exp(-1.0)) * 100, relative: 1e-12, "ID63")
        XCTAssertEqual(plain.infectionProbability(dose: Caimira.VectorisedFloat([0, 1e9])).values, [0, 100])
        // A more transmissible variant (a factor below one) needs a smaller dose for the same probability.
        var delta = concentration.infected
        delta.virus = Caimira.Virus.types["SARS_CoV_2_DELTA"]!
        let deltaModel = try Caimira.ExposureModel(concentrationModel: concentration.replacing(infected: delta), exposed: unprotected)
        assertClose(deltaModel.infectionProbability(dose: Caimira.VectorisedFloat(id63 * 0.51)).scalar!, (1 - exp(-1.0)) * 100, relative: 1e-12, "Delta")
    }

    func testTheIncidenceOfTheArea() {
        let cases = Caimira.Cases(geographicPopulation: 100_000, geographicCases: 68, ascertainmentBias: 5)
        let virus = Caimira.Virus.types["SARS_CoV_2"]!
        assertClose(cases.probabilityRandomIndividual(virus: virus), 0.0476, relative: 1e-12, "random person")
        assertClose(cases.probabilityMeetInfectedPerson(virus: virus, infected: 1, eventPopulation: 11), 0.3215092743361708, relative: 1e-9, "one of eleven")
        assertClose(cases.probabilityMeetInfectedPerson(virus: virus, infected: 2, eventPopulation: 11), 0.08034356078539336, relative: 1e-9, "two of eleven")
        var sevenDays = virus
        sevenDays.infectiousnessDays = 7
        assertClose(cases.probabilityRandomIndividual(virus: sevenDays), 0.0238, relative: 1e-12, "seven days")
    }

    func testAnExposureModelRefusesSampledDiametersWithSampledVentilation() throws {
        var generator = Caimira.SeededGenerator(seed: 3)
        let sampledBreathing = Caimira.MonteCarlo.expirationDistribution(named: "Breathing")!.build(50, using: &generator)
        let infected = try Caimira.InfectedPopulation(
            number: .constant(1), presence: Caimira.PeriodicInterval(period: 120, duration: 60), activity: Caimira.Activity.types["Seated"]!,
            mask: Caimira.Mask.types["No mask"]!, hostImmunity: 0, virus: Caimira.Virus.types["SARS_CoV_2_DELTA"]!, expiration: sampledBreathing)
        let exposed = try Caimira.Population(number: .constant(10), presence: Caimira.PeriodicInterval(period: 120, duration: 60),
                                             activity: Caimira.Activity.types["Standing"]!, mask: Caimira.Mask.types["Type I"]!, hostImmunity: 0)
        let room = Caimira.Room(volume: Caimira.VectorisedFloat(50), insideTemp: .constant(293), humidity: Caimira.VectorisedFloat(0.3))
        let sampledVentilation = Caimira.ConcentrationModel(
            room: room, ventilation: Caimira.AirChange(active: always, airExchangeRate: Caimira.VectorisedFloat([0.5, 1])), infected: infected)
        XCTAssertThrowsError(try Caimira.ExposureModel(concentrationModel: sampledVentilation, exposed: exposed)) { error in
            XCTAssertEqual(error as? Caimira.ModelError, .diameterAndRemovalBothVectorised)
        }
        let sampledHumidity = Caimira.ConcentrationModel(
            room: Caimira.Room(volume: Caimira.VectorisedFloat(50), insideTemp: .constant(293), humidity: Caimira.VectorisedFloat([0.3, 0.5])),
            ventilation: Caimira.AirChange(active: always, airExchangeRate: Caimira.VectorisedFloat(1)), infected: infected)
        XCTAssertThrowsError(try Caimira.ExposureModel(concentrationModel: sampledHumidity, exposed: exposed))
        let fine = Caimira.ConcentrationModel(room: room, ventilation: Caimira.AirChange(active: always, airExchangeRate: Caimira.VectorisedFloat(1)), infected: infected)
        XCTAssertNoThrow(try Caimira.ExposureModel(concentrationModel: fine, exposed: exposed))
        let varyingExposed = try Caimira.Population(number: .varying(try Caimira.IntPiecewiseConstant(transitionTimes: [0, 24], values: [3])), presence: nil,
                                                    activity: Caimira.Activity.types["Standing"]!, mask: Caimira.Mask.types["Type I"]!, hostImmunity: 0)
        XCTAssertThrowsError(try Caimira.ExposureModel(concentrationModel: fine, exposed: varyingExposed)) { error in
            XCTAssertEqual(error as? Caimira.ModelError, .exposedNotStatic)
        }
    }

    // MARK: Monte Carlo sampling (caimira/tests/test_predefined_distributions.py, test_sampleable_distribution.py, test_expiration.py)

    private func moments(_ samples: [Double]) -> (mean: Double, std: Double) {
        let mean = samples.reduce(0, +) / Double(samples.count)
        let variance = samples.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(samples.count)
        return (mean, sqrt(variance))
    }

    func testTheSamplersHaveTheRightMoments() {
        var generator = Caimira.SeededGenerator(seed: 11)
        let normal = moments(Caimira.Normal(mean: 1, standardDeviation: 0.5).generateSamples(400_000, using: &generator))
        assertClose(normal.mean, 1, relative: 0.01, "normal mean")
        assertClose(normal.std, 0.5, relative: 0.01, "normal spread")
        let uniform = moments(Caimira.Uniform(low: 10, high: 100).generateSamples(400_000, using: &generator))
        assertClose(uniform.mean, 55, relative: 0.01, "uniform mean")
        assertClose(uniform.std, 90 / sqrt(12.0), relative: 0.01, "uniform spread")
        let meanGaussian = -0.6872121723362303
        let sdGaussian = 0.10498338229297108
        let lognormal = moments(Caimira.LogNormal(meanGaussian: meanGaussian, standardDeviationGaussian: sdGaussian).generateSamples(400_000, using: &generator))
        assertClose(lognormal.mean, exp(meanGaussian + sdGaussian * sdGaussian / 2), relative: 0.01, "lognormal mean")
        assertClose(lognormal.std, sqrt((exp(sdGaussian * sdGaussian) - 1) * exp(2 * meanGaussian + sdGaussian * sdGaussian)), relative: 0.01, "lognormal spread")
        // An inverted parabola on (0, 10), by rejection and by the kernel: the mean is 5 and the spread sqrt(5).
        let parabola: @Sendable (Double) -> Double = { (-(5 - $0) * (5 - $0) + 25) / (500.0 / 3) }
        let custom = moments(Caimira.Custom(bounds: (0, 10), function: parabola, maxFunction: 0.15).generateSamples(400_000, using: &generator))
        assertClose(custom.mean, 5, relative: 0.01, "custom mean")
        assertClose(custom.std, sqrt(5), relative: 0.01, "custom spread")
        let grid = (0..<100).map { 0.1 + 9.8 * Double($0) / 99 }
        let kernel = moments(Caimira.CustomKernel(variable: grid, frequencies: grid.map(parabola), kernelBandwidth: 0.1).generateSamples(400_000, using: &generator))
        assertClose(kernel.mean, 5, relative: 0.01, "kernel mean")
        assertClose(kernel.std, sqrt(5), relative: 0.02, "kernel spread, widened a little by the kernel")
        let logCustom = Caimira.LogCustom(bounds: (0, 2), function: { _ in 1 }, maxFunction: 1.1).generateSamples(1000, using: &generator)
        XCTAssertTrue(logCustom.allSatisfy { $0 >= 1 && $0 <= 100 }, "ten to the power of the sample")
    }

    func testTheActivityAndViralLoadDistributionsMatchTheReports() {
        // Henriques et al. 2022, table 3 (the breathing rate in m3/h), as CAiMIRA's own test checks them.
        var generator = Caimira.SeededGenerator(seed: 5)
        let table: [(String, Double, Double)] = [("Seated", 0.51, 0.053), ("Standing", 0.57, 0.053), ("Light activity", 1.24, 0.12), ("Moderate activity", 1.77, 0.34), ("Heavy exercise", 3.28, 0.72)]
        for (name, mean, std) in table {
            let activity = Caimira.MonteCarlo.activityDistributions[name]!.build(300_000, using: &generator)
            let inhalation = moments(activity.inhalationRate.values)
            assertClose(inhalation.mean, mean, relative: 0, absolute: 0.01, "\(name) mean")
            assertClose(inhalation.std, std, relative: 0, absolute: 0.01, "\(name) spread")
            XCTAssertNotEqual(activity.inhalationRate, activity.exhalationRate, "drawn separately, as CAiMIRA draws them")
        }
        // The log10 viral load of the overall data: mean 6.22, spread 1.80.
        let virus = Caimira.MonteCarlo.virusDistributions["SARS_CoV_2"]!.build(1_000_000, using: &generator)
        let logLoad = moments(virus.viralLoadInSputum.values.map { log10($0) })
        assertClose(logLoad.mean, 6.22, relative: 0, absolute: 0.01, "log viral load mean")
        assertClose(logLoad.std, 1.80, relative: 0, absolute: 0.01, "log viral load spread")
        XCTAssertTrue(virus.viralLoadInSputum.values.allSatisfy { $0 >= 100 && $0 <= 1e10 })
        XCTAssertEqual(virus.transmissibilityFactor, 1)
        let dose = moments(virus.infectiousDose.values)
        assertClose(dose.mean, 55, relative: 0.01, "infectious dose")
        let viable = moments(virus.viableToRNARatio.values)
        assertClose(viable.mean, 0.305, relative: 0.01, "viable share")
        let mask = Caimira.MonteCarlo.maskDistributions["Cloth"]!.build(100_000, using: &generator)
        assertClose(moments(mask.etaInhale.values).mean, 0.225, relative: 0.01, "cloth inward")
        assertClose(moments(mask.etaExhale!.values).mean, 0.35, relative: 0.01, "cloth outward")
        XCTAssertNil(Caimira.MonteCarlo.maskDistributions["Type I"]!.build(10, using: &generator).etaExhale)
    }

    /// The analytic integral of the BLO volume, each mode a lognormal times the cube of the diameter.
    private func expectedAerosolVolume(factors: (B: Double, L: Double, O: Double)) -> Double {
        func modeVolume(_ cn: Double, _ mu: Double, _ sigma: Double) -> Double {
            let amplitude = cn * Double.pi / 6 * 1e-12
            let n = 3.0
            let ymin = (log(0.1) - mu) / (sqrt(2.0) * sigma) - n * sigma / sqrt(2.0)
            let ymax = (log(20.0) - mu) / (sqrt(2.0) * sigma) - n * sigma / sqrt(2.0)
            return amplitude * exp(n * mu + (n * sigma) * (n * sigma) / 2) * (erf(ymax) - erf(ymin)) / 2
        }
        return factors.B * modeVolume(0.06, 0.989541, 0.262364) + factors.L * modeVolume(0.2, 1.38629, 0.506818) + factors.O * modeVolume(0.0010008, 4.97673, 0.585005)
    }

    func testTheSampledDropletSizesGiveTheBLOAerosolVolume() {
        var generator = Caimira.SeededGenerator(seed: 7)
        let noMask = Caimira.Mask.types["No mask"]!
        let table: [(B: Double, L: Double, O: Double)] = [(1, 0, 0), (1, 1, 1), (1, 5, 5)]
        for factors in table {
            let expiration = Caimira.MonteCarlo.expirationDistribution(factors: factors).build(200_000, using: &generator)
            // The mean of the sampled aerosol volume sits within 2 percent of the analytic integral (its spread at
            // this sample size is 0.4 percent; CAiMIRA's own test takes 1 percent at 100 000 with retries).
            assertClose(expiration.aerosols(mask: noMask).mean, expectedAerosolVolume(factors: factors), relative: 0.02, "\(factors)")
            XCTAssertTrue(expiration.diameter.values.allSatisfy { $0 > -0.5 && $0 < 20.5 }, "within the long-range sizes, give or take the kernel")
        }
        let blo = Caimira.MonteCarlo.BLOModel(factors: (1, 0, 0))
        assertClose(blo.integrate(0.1, 20), 0.06 * (erf((log(20.0) - 0.989541) / (sqrt(2.0) * 0.262364)) - erf((log(0.1) - 0.989541) / (sqrt(2.0) * 0.262364))) / 2, relative: 1e-12, "cn of breathing")
        let office = Caimira.MonteCarlo.blendedExpiration(weights: ["Speaking": 1, "Breathing": 2])!
        let speaking = Caimira.MonteCarlo.expirationDistribution(factors: (1, 1.0 / 3, 1.0 / 3))
        XCTAssertEqual(office.cn, speaking.cn, accuracy: 1e-15, "an office is a third speaking: the factors blend")
    }

    func testTheSeededGeneratorRepeats() {
        var first = Caimira.SeededGenerator(seed: 42)
        var second = Caimira.SeededGenerator(seed: 42)
        XCTAssertEqual(Caimira.Normal(mean: 0, standardDeviation: 1).generateSamples(5, using: &first),
                       Caimira.Normal(mean: 0, standardDeviation: 1).generateSamples(5, using: &second))
        var third = Caimira.SeededGenerator(seed: 43)
        XCTAssertNotEqual(Caimira.Normal(mean: 0, standardDeviation: 1).generateSamples(5, using: &first),
                          Caimira.Normal(mean: 0, standardDeviation: 1).generateSamples(5, using: &third))
    }
}
