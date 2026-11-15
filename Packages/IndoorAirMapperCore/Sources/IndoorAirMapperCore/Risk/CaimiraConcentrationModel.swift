// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// CAiMIRA's `ConcentrationModel` (with its base `_ConcentrationModelBase`): the long-range virus
    /// concentration in a well-mixed room. Emission against removal (ventilation, settling and inactivation),
    /// solved stretch by stretch between the state changes (someone comes or goes, a window opens, the
    /// temperature changes), each stretch an exponential towards its own limit. Everything is normalised by
    /// the emission rate per person and put back at the end, so the time dependence is solved once.
    ///
    /// CAiMIRA caches the recursion per instance (`method_cache`) and computes on demand. The port does the same:
    /// the first question asked of the model solves the concentration at every state change once, together with
    /// the removal rate and the limit of each stretch (constant within it, as CAiMIRA's lookups make them), and
    /// keeps them. Nothing is computed when the model is built, so `ExposureModel` can still refuse a model whose
    /// sampled parts cannot be combined, as CAiMIRA's `__post_init__` does.
    public struct ConcentrationModel: Sendable {
        public let room: Room
        public let ventilation: any VentilationModel
        public let infected: InfectedPopulation
        /// The droplet diameter shrinks by this once in the air (after the mask).
        public let evaporationFactor: Double
        /// `state_change_times`: zero, the presence transitions and the ventilation transitions, sorted.
        public let stateChangeTimes: [Double]

        private let cache = SolutionCache()

        public init(room: Room, ventilation: any VentilationModel, infected: InfectedPopulation, evaporationFactor: Double = Data.evaporationFactor) {
            self.room = room
            self.ventilation = ventilation
            self.infected = infected
            self.evaporationFactor = evaporationFactor
            var times = Set<Double>([0])
            times.formUnion(infected.presenceInterval().transitionTimes())
            times.formUnion(ventilation.transitionTimes(room: room))
            stateChangeTimes = times.sorted()
        }

        /// `population`: the emitters.
        public var population: InfectedPopulation { infected }
        public var virus: Virus { infected.virus }

        /// `min_background_concentration`: what the concentration decays towards.
        public var minBackgroundConcentration: Double { Data.minBackgroundConcentration }

        /// `normalization_factor`: the emission rate per person, put back at the end.
        public func normalizationFactor() -> VectorisedFloat { constants().normalization }

        /// `removal_rate` in h^-1: settling (from the droplet's settling speed over a 1.5 m source height),
        /// the virus's inactivation at the room's humidity and temperature, and the ventilation.
        public func removalRate(time: Double) -> VectorisedFloat {
            constants().deposition
                + virus.decayConstant(humidity: room.humidity, insideTemp: room.insideTemp.value(time))
                + ventilation.airExchange(room: room, time: time)
        }

        /// `infectious_virus_removal_rate`, CAiMIRA's older name for the same thing.
        public func infectiousVirusRemovalRate(time: Double) -> VectorisedFloat { removalRate(time: time) }

        /// `_normed_concentration_limit`: where the concentration would settle if nothing changed again.
        /// Not a number where the removal rate is zero.
        public func normedConcentrationLimit(time: Double) -> VectorisedFloat {
            normedConcentrationLimit(time: time, removal: removalRate(time: time))
        }

        private func normedConcentrationLimit(time: Double, removal: VectorisedFloat) -> VectorisedFloat {
            let people = Double(population.peoplePresent(time))
            let volume = room.volume
            let background = minBackgroundConcentration / normalizationFactor()
            let count = max(removal.count, volume.count, background.count)
            var result = [Double](repeating: 0, count: count)
            removal.values.withUnsafeBufferPointer { r in
                volume.values.withUnsafeBufferPointer { v in
                    background.values.withUnsafeBufferPointer { b in
                        let rs = removal.isScalar, vs = volume.isScalar, bs = background.isScalar
                        for i in 0..<count {
                            let removalHere = rs ? r[0] : r[i]
                            let inverse = removalHere == 0 ? Double.nan : 1 / removalHere
                            result[i] = people * inverse / (vs ? v[0] : v[i]) + (bs ? b[0] : b[i])
                        }
                    }
                }
            }
            return VectorisedFloat(result)
        }

        /// `_first_presence_time`: before it the concentration is the background.
        public func firstPresenceTime() -> Double {
            infected.presenceInterval().boundaries()[0].start
        }

        /// `last_state_change`: the nearest state change before the time; at a state change, the one before.
        public func lastStateChange(time: Double) -> Double {
            stateChangeTimes[lastStateChangeIndex(time: time)]
        }

        private func lastStateChangeIndex(time: Double) -> Int {
            // np.searchsorted(times, time): the first index whose time is at or after the given one, less one.
            var low = 0
            var high = stateChangeTimes.count
            while low < high {
                let mid = (low + high) / 2
                if stateChangeTimes[mid] < time { low = mid + 1 } else { high = mid }
            }
            return max(low - 1, 0)
        }

        /// The solved values at the state changes.
        private struct Solution {
            /// The normalised concentration at each state change.
            var concentration: [VectorisedFloat]
            /// The removal rate and the limit on the stretch that ends at each state change.
            var removal: [VectorisedFloat]
            var limit: [VectorisedFloat]
        }

        /// The parts of the model that do not depend on the time, computed once: they are vectorised over the
        /// sampled droplet diameters and the biology, and CAiMIRA caches them per instance too (`method_cache`).
        private struct Constants {
            /// `k` in `removal_rate`: the settling speed over the 1.5 m source height, per hour.
            var deposition: VectorisedFloat
            /// `normalization_factor`: the emission rate per person when present.
            var normalization: VectorisedFloat
            var aerosols: VectorisedFloat
            var emissionPerAerosolPerPerson: VectorisedFloat
            /// `long_range_fraction_deposited` for this model's droplets.
            var fractionDeposited: VectorisedFloat
        }

        /// Two locks, one per value: solving the state changes reads the constants, so they must never share
        /// a lock (NSLock is not recursive).
        private final class SolutionCache: @unchecked Sendable {
            private let solutionLock = NSLock()
            private let constantsLock = NSLock()
            private var solution: Solution?
            private var constants: Constants?

            func get(_ make: () -> Solution) -> Solution {
                solutionLock.lock()
                defer { solutionLock.unlock() }
                if let solution { return solution }
                let made = make()
                solution = made
                return made
            }

            func constants(_ make: () -> Constants) -> Constants {
                constantsLock.lock()
                defer { constantsLock.unlock() }
                if let constants { return constants }
                let made = make()
                constants = made
                return made
            }
        }

        private func constants() -> Constants {
            cache.constants {
                let settlingVelocity = infected.particle.settlingVelocity(evaporationFactor: evaporationFactor)
                let sourceHeight = 1.5
                return Constants(deposition: settlingVelocity * 3600 / sourceHeight,
                                 normalization: infected.emissionRatePerPersonWhenPresent(),
                                 aerosols: infected.aerosols(),
                                 emissionPerAerosolPerPerson: infected.emissionRatePerAerosolPerPersonWhenPresent(),
                                 fractionDeposited: infected.particle.fractionDeposited(evaporationFactor: evaporationFactor))
            }
        }

        /// `infected.aerosols()`, kept once.
        public func infectedAerosols() -> VectorisedFloat { constants().aerosols }
        /// `infected.emission_rate_per_aerosol_per_person_when_present()`, kept once.
        public func infectedEmissionRatePerAerosolPerPerson() -> VectorisedFloat { constants().emissionPerAerosolPerPerson }
        /// `infected.particle.fraction_deposited(evaporation_factor)`, kept once.
        public func infectedFractionDeposited() -> VectorisedFloat { constants().fractionDeposited }

        private func solution() -> Solution {
            cache.get {
                var solved = Solution(concentration: [], removal: [], limit: [])
                let firstPresence = firstPresenceTime()
                let background = minBackgroundConcentration / normalizationFactor()
                for (index, time) in stateChangeTimes.enumerated() {
                    let removal = removalRate(time: time)
                    let limit = normedConcentrationLimit(time: time, removal: removal)
                    solved.removal.append(removal)
                    solved.limit.append(limit)
                    if time <= firstPresence {
                        solved.concentration.append(background)
                    } else {
                        solved.concentration.append(step(time: time, from: solved.concentration[index - 1], at: stateChangeTimes[index - 1],
                                                         removal: removal, limit: limit))
                    }
                }
                return solved
            }
        }

        /// One stretch of `_normed_concentration`: from the value at the last state change to the time, in one
        /// pass over the samples: `limit * (1 - exp(-removal * dt)) + atLastChange * exp(-removal * dt)`, and where
        /// the removal rate is zero the concentration grows in a straight line, `dt * people / volume`.
        private func step(time: Double, from atLastChange: VectorisedFloat, at lastChange: Double,
                          removal: VectorisedFloat, limit: VectorisedFloat) -> VectorisedFloat {
            let deltaTime = time - lastChange
            let people = Double(population.peoplePresent(time))
            let volume = room.volume
            let count = max(removal.count, volume.count, limit.count, atLastChange.count)
            var result = [Double](repeating: 0, count: count)
            removal.values.withUnsafeBufferPointer { r in
                limit.values.withUnsafeBufferPointer { l in
                    atLastChange.values.withUnsafeBufferPointer { c in
                        volume.values.withUnsafeBufferPointer { v in
                            let rs = removal.isScalar, ls = limit.isScalar, cs = atLastChange.isScalar, vs = volume.isScalar
                            for i in 0..<count {
                                let removalHere = rs ? r[0] : r[i]
                                let decay = Foundation.exp(-removalHere * deltaTime)
                                let current = removalHere == 0
                                    ? deltaTime * people / (vs ? v[0] : v[i])
                                    : (ls ? l[0] : l[i]) * (1 - decay)
                                result[i] = current + (cs ? c[0] : c[i]) * decay
                            }
                        }
                    }
                }
            }
            return VectorisedFloat(result)
        }

        /// One stretch of `normed_integrated_concentration`, added into the running total in one pass over the
        /// samples: `limit * dt + (limit - concentrationAtStart) * (exp(-removal * dt) - 1) / removal`.
        private func addIntegratedStretch(into total: inout [Double], limit: VectorisedFloat, concentrationAtStart: VectorisedFloat,
                                          removal: VectorisedFloat, deltaTime: Double) {
            let count = max(limit.count, concentrationAtStart.count, removal.count)
            if total.count < count {
                total = [Double](repeating: total.first ?? 0, count: count)
            }
            removal.values.withUnsafeBufferPointer { r in
                limit.values.withUnsafeBufferPointer { l in
                    concentrationAtStart.values.withUnsafeBufferPointer { c in
                        let rs = removal.isScalar, ls = limit.isScalar, cs = concentrationAtStart.isScalar
                        for i in 0..<count {
                            let removalHere = rs ? r[0] : r[i]
                            let limitHere = ls ? l[0] : l[i]
                            total[i] += limitHere * deltaTime
                                + (limitHere - (cs ? c[0] : c[i])) * (Foundation.exp(-removalHere * deltaTime) - 1) / removalHere
                        }
                    }
                }
            }
        }

        /// The removal rate and limit holding on the stretch after a state change (the same for every time in
        /// it, as the open-closed intervals make them).
        private func stretchValues(afterIndex index: Int, time: Double, solved: Solution) -> (removal: VectorisedFloat, limit: VectorisedFloat) {
            if index + 1 < stateChangeTimes.count {
                return (solved.removal[index + 1], solved.limit[index + 1])
            }
            let removal = removalRate(time: time)
            return (removal, normedConcentrationLimit(time: time, removal: removal))
        }

        /// `_normed_concentration`: the concentration at a time, divided by the normalisation factor.
        public func normedConcentration(time: Double) -> VectorisedFloat {
            if time <= firstPresenceTime() {
                return minBackgroundConcentration / normalizationFactor()
            }
            let solved = solution()
            let index = lastStateChangeIndex(time: time)
            let values = stretchValues(afterIndex: index, time: time, solved: solved)
            return step(time: time, from: solved.concentration[index], at: stateChangeTimes[index], removal: values.removal, limit: values.limit)
        }

        /// `concentration`: virions per m3 at a time.
        public func concentration(time: Double) -> VectorisedFloat {
            normedConcentration(time: time) * normalizationFactor()
        }

        /// `normed_integrated_concentration`: the integral of the normalised concentration from start to stop,
        /// stretch by stretch between the state changes.
        public func normedIntegratedConcentration(start: Double, stop: Double) -> VectorisedFloat {
            if stop <= firstPresenceTime() {
                return (stop - start) * minBackgroundConcentration / normalizationFactor()
            }
            let solved = solution()
            var changeTimes = stateChangeTimes
            if stop > changeTimes[changeTimes.count - 1] {
                changeTimes.append(stop)
            }
            var total = [0.0]
            for index in 0..<(changeTimes.count - 1) {
                let intervalStart = changeTimes[index]
                let intervalStop = changeTimes[index + 1]
                if start > intervalStop || stop < intervalStart { continue }
                let clippedStart = max(intervalStart, start)
                let clippedStop = min(intervalStop, stop)
                let concentrationAtStart = clippedStart == intervalStart ? solved.concentration[index] : normedConcentration(time: clippedStart)
                let values = stretchValues(afterIndex: index, time: clippedStop, solved: solved)
                addIntegratedStretch(into: &total, limit: values.limit, concentrationAtStart: concentrationAtStart,
                                     removal: values.removal, deltaTime: clippedStop - clippedStart)
            }
            return VectorisedFloat(total)
        }

        /// `integrated_concentration`: virions per m3 times hours, between two times.
        public func integratedConcentration(start: Double, stop: Double) -> VectorisedFloat {
            normedIntegratedConcentration(start: start, stop: stop) * normalizationFactor()
        }

        /// The same model with other infected (`dataclasses.replace`).
        public func replacing(infected: InfectedPopulation) -> ConcentrationModel {
            ConcentrationModel(room: room, ventilation: ventilation, infected: infected, evaporationFactor: evaporationFactor)
        }
    }
}
