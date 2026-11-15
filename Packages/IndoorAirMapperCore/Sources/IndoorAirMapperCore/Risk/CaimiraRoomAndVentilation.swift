// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// CAiMIRA's `Room`: the volume (m3), the inside temperature (K) over the day, the humidity (0 to 1) and
    /// the design capacity.
    public struct Room: Equatable, Sendable {
        public var volume: VectorisedFloat
        public var insideTemp: PiecewiseConstant
        public var humidity: VectorisedFloat
        public var capacity: Int?

        public init(volume: VectorisedFloat, insideTemp: PiecewiseConstant = .constant(293), humidity: VectorisedFloat = VectorisedFloat(0.5), capacity: Int? = nil) {
            self.volume = volume
            self.insideTemp = insideTemp
            self.humidity = humidity
            self.capacity = capacity
        }
    }

    /// CAiMIRA's `_VentilationBase`: a way air is replaced or filtered, as an air change rate (per hour) that
    /// may depend on the time only through declared transition times.
    public protocol VentilationModel: Sendable {
        func transitionTimes(room: Room) -> Set<Double>
        func airExchange(room: Room, time: Double) -> VectorisedFloat
    }

    /// CAiMIRA's `AirChange`: a rate in air changes per hour while active, whatever the room's volume.
    public struct AirChange: VentilationModel, Sendable {
        public var active: any Interval
        public var airExchangeRate: VectorisedFloat

        public init(active: any Interval, airExchangeRate: VectorisedFloat) {
            self.active = active
            self.airExchangeRate = airExchangeRate
        }

        public func transitionTimes(room: Room) -> Set<Double> { active.transitionTimes() }

        public func airExchange(room: Room, time: Double) -> VectorisedFloat {
            active.triggered(time) ? airExchangeRate : VectorisedFloat(0)
        }
    }

    /// CAiMIRA's `HVACMechanical`: a mechanical flow in m3/h while running, divided by the room's volume.
    public struct HVACMechanical: VentilationModel, Sendable {
        public var active: any Interval
        public var flow: VectorisedFloat

        public init(active: any Interval, flow: VectorisedFloat) {
            self.active = active
            self.flow = flow
        }

        public func transitionTimes(room: Room) -> Set<Double> { active.transitionTimes() }

        public func airExchange(room: Room, time: Double) -> VectorisedFloat {
            active.triggered(time) ? flow / room.volume : VectorisedFloat(0)
        }
    }

    /// CAiMIRA's `HEPAFilter`: a filter unit moving a flow in m3/h while switched on, divided by the volume.
    public struct HEPAFilter: VentilationModel, Sendable {
        public var active: any Interval
        public var flow: VectorisedFloat

        public init(active: any Interval, flow: VectorisedFloat) {
            self.active = active
            self.flow = flow
        }

        public func transitionTimes(room: Room) -> Set<Double> { active.transitionTimes() }

        public func airExchange(room: Room, time: Double) -> VectorisedFloat {
            active.triggered(time) ? flow / room.volume : VectorisedFloat(0)
        }
    }

    /// CAiMIRA's `CustomVentilation`: the air change rate given directly as a value over the day.
    public struct CustomVentilation: VentilationModel, Sendable {
        public var ventilationValue: PiecewiseConstant

        public init(ventilationValue: PiecewiseConstant) { self.ventilationValue = ventilationValue }

        public func transitionTimes(room: Room) -> Set<Double> { Set(ventilationValue.transitionTimes) }

        public func airExchange(room: Room, time: Double) -> VectorisedFloat { ventilationValue.value(time) }
    }

    /// CAiMIRA's `MultipleVentilation`: several sources added together.
    public struct MultipleVentilation: VentilationModel, Sendable {
        public var ventilations: [any VentilationModel]

        public init(_ ventilations: [any VentilationModel]) { self.ventilations = ventilations }

        public func transitionTimes(room: Room) -> Set<Double> {
            ventilations.reduce(into: Set<Double>()) { $0.formUnion($1.transitionTimes(room: room)) }
        }

        public func airExchange(room: Room, time: Double) -> VectorisedFloat {
            ventilations.reduce(VectorisedFloat(0)) { $0 + $1.airExchange(room: room, time: time) }
        }
    }

    /// CAiMIRA's `WindowOpening`: the part shared by the sliding and the hinged window. Air moves by buoyancy
    /// when the window is open: the inside is taken at least `minDeltaT` warmer than the outside, and the
    /// flow follows the square root of the temperature difference over the window's height.
    public struct WindowOpening: Equatable, Sendable {
        public var active: any Interval
        public var outsideTemp: PiecewiseConstant
        public var windowHeight: VectorisedFloat
        public var openingLength: VectorisedFloat
        public var numberOfWindows: Int
        public var minDeltaT: Double

        public init(active: any Interval, outsideTemp: PiecewiseConstant, windowHeight: VectorisedFloat,
                    openingLength: VectorisedFloat, numberOfWindows: Int = 1, minDeltaT: Double = 0.1) {
            self.active = active
            self.outsideTemp = outsideTemp
            self.windowHeight = windowHeight
            self.openingLength = openingLength
            self.numberOfWindows = numberOfWindows
            self.minDeltaT = minDeltaT
        }

        public static func == (a: WindowOpening, b: WindowOpening) -> Bool {
            a.active.boundaries() == b.active.boundaries() && a.outsideTemp == b.outsideTemp
                && a.windowHeight == b.windowHeight && a.openingLength == b.openingLength
                && a.numberOfWindows == b.numberOfWindows && a.minDeltaT == b.minDeltaT
        }

        public func transitionTimes(room: Room) -> Set<Double> {
            var times = active.transitionTimes()
            times.formUnion(room.insideTemp.transitionTimes)
            times.formUnion(outsideTemp.transitionTimes)
            return times
        }

        /// `WindowOpening.air_exchange`, given the discharge coefficient of the window kind.
        public func airExchange(room: Room, time: Double, dischargeCoefficient: VectorisedFloat) -> VectorisedFloat {
            if !active.triggered(time) { return VectorisedFloat(0) }
            let outside = outsideTemp.value(time)
            let inside = VectorisedFloat.maximum(room.insideTemp.value(time), outside + minDeltaT)
            let gradient = (inside - outside) / outside
            let root = VectorisedFloat.sqrt(9.81 * windowHeight * gradient)
            let area = windowHeight * openingLength * Double(numberOfWindows)
            return (3600 / (3 * room.volume)) * dischargeCoefficient * area * root
        }
    }

    /// CAiMIRA's `SlidingWindow`: a sliding or side-hung window, with the measured average discharge
    /// coefficient of 0.6.
    public struct SlidingWindow: VentilationModel, Equatable, Sendable {
        public var window: WindowOpening

        public init(active: any Interval, outsideTemp: PiecewiseConstant, windowHeight: VectorisedFloat,
                    openingLength: VectorisedFloat, numberOfWindows: Int = 1, minDeltaT: Double = 0.1) {
            window = WindowOpening(active: active, outsideTemp: outsideTemp, windowHeight: windowHeight,
                                   openingLength: openingLength, numberOfWindows: numberOfWindows, minDeltaT: minDeltaT)
        }

        public var dischargeCoefficient: VectorisedFloat { VectorisedFloat(Data.slidingWindowDischargeCoefficient) }

        public func transitionTimes(room: Room) -> Set<Double> { window.transitionTimes(room: room) }

        public func airExchange(room: Room, time: Double) -> VectorisedFloat {
            window.airExchange(room: room, time: time, dischargeCoefficient: dischargeCoefficient)
        }
    }

    /// CAiMIRA's `HingedWindow`: a top-hung or bottom-hung window. Its discharge coefficient follows the UK
    /// government spreadsheet (BB101 section 8.3): a maximum and a rate by the width to height ratio, and the
    /// opening angle from the opening length.
    public struct HingedWindow: VentilationModel, Equatable, Sendable {
        public var window: WindowOpening
        public var windowWidth: VectorisedFloat

        public init(active: any Interval, outsideTemp: PiecewiseConstant, windowHeight: VectorisedFloat,
                    openingLength: VectorisedFloat, windowWidth: VectorisedFloat, numberOfWindows: Int = 1, minDeltaT: Double = 0.1) {
            window = WindowOpening(active: active, outsideTemp: outsideTemp, windowHeight: windowHeight,
                                   openingLength: openingLength, numberOfWindows: numberOfWindows, minDeltaT: minDeltaT)
            self.windowWidth = windowWidth
        }

        public var dischargeCoefficient: VectorisedFloat {
            let ratio = windowWidth / window.windowHeight
            let rate = ratio.map { r -> Double in
                if r < 0.5 { return 0.06 }
                if r < 1 { return 0.048 }
                if r < 2 { return 0.04 }
                return 0.038
            }
            let maximum = ratio.map { r -> Double in
                if r < 0.5 { return 0.612 }
                if r < 1 { return 0.589 }
                if r < 2 { return 0.563 }
                return 0.548
            }
            let angle = (window.openingLength / (2 * window.windowHeight)).map { 2 * asin($0) * 180 / Double.pi }
            return maximum * (1 - VectorisedFloat.exp(-rate * angle))
        }

        public func transitionTimes(room: Room) -> Set<Double> { window.transitionTimes(room: room) }

        public func airExchange(room: Room, time: Double) -> VectorisedFloat {
            window.airExchange(room: room, time: time, dischargeCoefficient: dischargeCoefficient)
        }
    }
}
