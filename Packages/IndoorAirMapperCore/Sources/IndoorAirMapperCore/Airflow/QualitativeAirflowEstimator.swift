import Foundation
import simd

/// The relative influence field of spec §61: supply influence plus sink influence, restricted to usable room space.
/// Magnitudes are dimensionless relative weights used only to pick a direction. They are never a speed.
struct AirflowField: Sendable {
    private struct Supply: Sendable {
        var position: SIMD3<Float>
        var directions: [SIMD3<Float>]
    }

    private struct Sink: Sendable {
        var position: SIMD3<Float>
        var reach: Float
    }

    private let supplies: [Supply]
    private let sinkVents: [Sink]
    var sinks: [SIMD3<Float>] { sinkVents.map(\.position) }
    /// Nil when there is no usable geometry. The field is then defined everywhere.
    private(set) var space: AirflowSpace?

    /// The same influences over a different usable space, for air still inside a piece of furniture's box.
    func replacingSpace(_ space: AirflowSpace) -> AirflowField {
        var copy = self
        copy.space = space
        return copy
    }

    init(input: AirflowInput) {
        supplies = input.hvac.compactMap { vent in
            let directions = AirflowVents.dischargeDirections(for: vent)
            return directions.isEmpty ? nil : Supply(position: vent.transform.position, directions: directions)
        }
        sinkVents = input.hvac.filter(AirflowVents.isSink).map { Sink(position: $0.transform.position, reach: AirflowVents.sinkReach(of: $0)) }
        space = input.geometry.flatMap(AirflowSpace.init)
    }

    /// Unit direction at `point`, or nil where air has no meaningful direction: outside the room, inside an obstacle,
    /// or where influences cancel (stagnation).
    func direction(at point: SIMD3<Float>) -> SIMD3<Float>? {
        guard SpatialMath.isFinite(point) else { return nil }
        if let space, !space.isUsable(point) { return nil }
        let vector = influence(at: point)
        let length = simd_length(vector)
        guard length.isFinite, length >= AirflowConstants.stagnationThreshold else { return nil }
        return vector / length
    }

    /// How far into a supply's throw `point` lies: that supply's own relative influence there as a share of its
    /// value at the vent, taking the strongest supply and throw. 1 at a vent, falling along the throw, and near
    /// zero beside or behind it. Other vents do not change it, so the throw of each supply is its own.
    func throwShare(at point: SIMD3<Float>) -> Float {
        let peak = 1 + AirflowConstants.supplyAngularWeightFloor
        var strongest: Float = 0
        for supply in supplies {
            let offset = point - supply.position
            let distance = simd_length(offset)
            let decay = Self.decay(distance)
            for direction in supply.directions {
                let alignment: Float = distance > AirflowConstants.degenerateLength ? max(0, simd_dot(direction, offset / distance)) : 1
                strongest = max(strongest, decay * (alignment + AirflowConstants.supplyAngularWeightFloor) / peak)
            }
        }
        return strongest
    }

    /// The direction of general drift at `point`: toward the returns and exhausts, the nearest pulling hardest,
    /// because the air that comes into a room leaves there. Without any, drift keeps to the field direction.
    /// With a `route`, drift follows the way through the room to that one return or exhaust: the pathways of a
    /// room are shared between its outlets, so each pathway carries its share of the air to its own.
    /// `straight` says the way to the route's target is already known to be clear, so it is not looked at again.
    func driftDirection(at point: SIMD3<Float>, along route: AirflowDriftRoute? = nil, straight: Bool = false) -> SIMD3<Float>? {
        guard !sinks.isEmpty else { return direction(at: point) }
        guard SpatialMath.isFinite(point) else { return nil }
        if let space, !space.isUsable(point) { return nil }
        if let route { return straight ? AirflowVents.unit(route.target - point) : route.direction(from: point) }
        var total = SIMD3<Float>(repeating: 0)
        for sink in sinks {
            let offset = sink - point
            let distance = max(simd_length(offset), AirflowConstants.sinkClampDistanceMeters)
            total += offset / (distance * distance * distance)
        }
        return AirflowVents.unit(total)
    }

    func isNearSink(_ point: SIMD3<Float>) -> Bool {
        sinks.contains { simd_distance($0, point) <= AirflowConstants.sinkClampDistanceMeters }
    }

    private func influence(at point: SIMD3<Float>) -> SIMD3<Float> {
        var total = SIMD3<Float>(repeating: 0)
        for supply in supplies {
            let offset = point - supply.position
            let distance = simd_length(offset)
            let decay = Self.decay(distance)
            // A four-way diffuser shares one vent's influence across its throws, so it does not outweigh a single throw vent.
            let share = 1 / Float(supply.directions.count)
            for direction in supply.directions {
                // At the vent itself there is no angle to measure, and the throw direction is the natural answer.
                let alignment: Float = distance > AirflowConstants.degenerateLength ? max(0, simd_dot(direction, offset / distance)) : 1
                total += direction * decay * (alignment + AirflowConstants.supplyAngularWeightFloor) * share
            }
        }
        for sink in sinkVents {
            let offset = sink.position - point
            let distance = simd_length(offset)
            // Exactly at the grille the direction to it is undefined, so the sink adds nothing there (spec §63).
            guard distance > AirflowConstants.degenerateLength else { continue }
            total += (offset / distance) * Self.sinkDecay(distance: max(distance, AirflowConstants.sinkClampDistanceMeters), reach: sink.reach)
        }
        return total
    }

    /// A return's or exhaust's pull: one half at one grille width (`reach`), then falling with the fourth power of
    /// distance, so two grille widths out it is about a twentieth. Air approaches a return from all sides, so its
    /// pull is gone within about one grille size (CIBSE; Int-Hout).
    static func sinkDecay(distance: Float, reach: Float) -> Float {
        let scaled = distance / reach
        let squared = scaled * scaled
        return 1 / (1 + squared * squared)
    }

    /// 1 at the vent, one half at `decayDistanceMeters`, falling off with the square of distance beyond that.
    private static func decay(_ distance: Float) -> Float {
        let scaled = distance / AirflowConstants.decayDistanceMeters
        return 1 / (1 + scaled * scaled)
    }
}

/// A qualitative "Estimated Air Movement" picture from room geometry and annotated vents (spec §57 to §67).
/// This is a visualization aid, not CFD. It never produces speeds, flow rates, or air changes.
public struct QualitativeAirflowEstimator: AirflowEstimating {
    public init() {}

    public func estimate(_ input: AirflowInput) throws -> AirflowEstimate {
        // Vents just outside the simplified room model are taken onto its surfaces, for the estimate only.
        let (input, moved) = AirflowVentPlacement.placed(input)
        let arrows = input.hvac.flatMap(AirflowVents.arrows)
        let pathways = input.includeStreamlines ? StreamlineGenerator.pathways(input: input, estimator: self) : StreamlineGenerator.Pathways()
        let streamlines = pathways.drawn
        let gridArrows = input.settings.detail == .more ? AirflowDirectionGrid.arrows(field: field(for: input)) : nil
        let ventNotes = AirflowVentPlacement.notes(input: input, moved: moved, traced: pathways.traced)
        let supplies = input.hvac.filter { $0.type == .supply }.map(\.transform.position)
        let notEstimatedMarks = AirflowNotEstimated.marks(field: field(for: input), supplies: supplies)
        AppLog.airflow.debug("Estimated air movement: \(arrows.count, privacy: .public) arrows, \(streamlines.count, privacy: .public) streamlines, \(gridArrows?.count ?? 0, privacy: .public) direction arrows")
        return AirflowEstimate(arrows: arrows, streamlines: streamlines, gridArrows: gridArrows, ventNotes: ventNotes, notEstimatedMarks: notEstimatedMarks, generatedAt: Date())
    }

    /// Unit direction of the estimated air movement at `point`, or nil outside the room, inside an obstacle,
    /// or where the influences cancel.
    public func fieldDirection(at point: SIMD3<Float>, input: AirflowInput) -> SIMD3<Float>? {
        field(for: input).direction(at: point)
    }

    func field(for input: AirflowInput) -> AirflowField {
        AirflowField(input: input)
    }
}
