import Foundation
import simd

/// The relative influence field of spec §61: supply influence plus sink influence, restricted to usable room space.
/// Magnitudes are dimensionless relative weights used only to pick a direction. They are never a speed.
struct AirflowField: Sendable {
    private struct Supply: Sendable {
        var id: UUID
        var position: SIMD3<Float>
        var directions: [SIMD3<Float>]
    }

    private struct Sink: Sendable {
        var position: SIMD3<Float>
        var reach: Float
    }

    private let supplies: [Supply]
    private let sinkVents: [Sink]
    /// Nil when there is no usable geometry. The field is then defined everywhere.
    private(set) var space: AirflowSpace?

    /// The same influences over a different usable space, for air still inside a piece of furniture's box.
    func replacingSpace(_ space: AirflowSpace) -> AirflowField {
        var copy = self
        copy.space = space
        return copy
    }

    init(input: AirflowInput) {
        let space = input.geometry.flatMap(AirflowSpace.init)
        supplies = input.hvac.compactMap { vent in
            // Task 68: a floor register at the foot of a wall sends its air up and into the room, as its fan does.
            if let space, let into = AirflowWallFootRegister.intoRoom(for: vent, space: space) {
                return Supply(id: vent.id, position: vent.transform.position, directions: [AirflowWallFootRegister.axis(into: into)])
            }
            let directions = AirflowVents.dischargeDirections(for: vent)
            return directions.isEmpty ? nil : Supply(id: vent.id, position: vent.transform.position, directions: directions)
        }
        sinkVents = input.hvac.filter(AirflowVents.isSink).map { Sink(position: $0.transform.position, reach: AirflowVents.sinkReach(of: $0)) }
        self.space = space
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

    /// Task 74: the relative strength of a supply's own jet this far along its line: 1 at the vent, one half at
    /// `decayDistanceMeters`. The line is the jet, so there is no angle to measure.
    static func jetStrength(afterMeters travelled: Float) -> Float {
        decay(travelled)
    }

    /// Task 74: true when some other supply's jet is stronger at `point` than the jet of `ownID` with `ownStrength`
    /// there: that other supply's strength falls with the distance from it and with how far `point` lies off its
    /// throws. Where another jet is stronger, a line ends.
    func isAnotherJetStronger(than ownID: UUID, ownStrength: Float, at point: SIMD3<Float>) -> Bool {
        supplies.contains { supply in
            guard supply.id != ownID else { return false }
            let offset = point - supply.position
            let distance = simd_length(offset)
            let alignment: Float = distance > AirflowConstants.degenerateLength
                ? supply.directions.map { max(0, simd_dot($0, offset / distance)) }.max() ?? 0
                : 1
            return Self.decay(distance) * alignment > ownStrength
        }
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
        // Vents just outside the simplified room model are taken onto its surfaces, for the estimate only. Since
        // task b85 they are moved in when saved, so this is a safety net the app records when it acts.
        // An explicit off answer can survive in older data. Other vents are hypothetical.
        var scenario = input
        scenario.hvac.removeAll { $0.airAnswer == .systemOff }
        let input = AirflowVentPlacement.placed(scenario).input
        let field = field(for: input)
        let arrows = input.hvac.flatMap(AirflowVents.arrows)
        // Task 68: the jet lines are traced even when they are not drawn, because where a supply's air is decides
        // which places walls hide from it.
        let fans = StreamlineGenerator.pathways(input: input, estimator: self)
        let pathways = input.includeStreamlines ? fans : StreamlineGenerator.Pathways()
        let streamlines = pathways.drawn
        let gridArrows = input.settings.detail == .more
            ? AirflowDirectionGrid.arrows(space: field.space, streamlines: streamlines)
            : nil
        let ventNotes = AirflowVentPlacement.notes(input: input, traced: pathways.traced)
        let sources = input.hvac.filter { $0.type == .supply }.map { vent in
            AirflowNotEstimated.SupplyAir(grille: vent.transform.position, alongFan: AirflowNotEstimated.airPlaces(of: fans.traced.filter { $0.sourceHVACID == vent.id }))
        }
        var places = AirflowNotEstimated.places(field: field, sources: sources)
        // Task 68: a room that is mostly not estimated says so in one line instead of a field of marks.
        let isMostlyNotEstimated = places?.isMostlyNotEstimated == true
        if isMostlyNotEstimated { places?.marks = [] }
        AppLog.airflow.debug("Estimated air movement: \(arrows.count, privacy: .public) arrows, \(streamlines.count, privacy: .public) streamlines, \(gridArrows?.count ?? 0, privacy: .public) direction arrows")
        let rings = input.hvac.compactMap(AirflowVents.drawRing)
        return AirflowEstimate(
            arrows: arrows, streamlines: streamlines, gridArrows: gridArrows, ventNotes: ventNotes, notEstimatedMarks: places?.marks, lessSurePoints: places?.lessSure,
            roomNotEstimated: isMostlyNotEstimated ? true : nil,
            drawRings: rings.isEmpty ? nil : rings,
            roomAirMixedLabelPosition: input.hvac.isEmpty ? nil : field.space.flatMap {
                AirflowRoomAirMixed.labelPosition(in: $0, streamlines: streamlines, rings: rings)
            },
            generatedAt: Date()
        )
    }

    /// Raw heuristic for inspecting vent influences. It can point forward throughout a
    /// recirculating room, so it is never the source of a direction arrow.
    public func fieldDirection(at point: SIMD3<Float>, input: AirflowInput) -> SIMD3<Float>? {
        field(for: input).direction(at: point)
    }

    func field(for input: AirflowInput) -> AirflowField {
        AirflowField(input: input)
    }
}
