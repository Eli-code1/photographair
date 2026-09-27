import Foundation
import simd

/// One scoring factor's result for one candidate.
struct PlacementScorePart: Sendable {
    enum Factor: String, Sendable, CaseIterable {
        case height, supplyDistance, returnPath, centrality, wallClearance, openingClearance, existingSurface, coverage
    }

    let factor: Factor
    let weight: Double
    /// 0...1 share of the weight earned.
    let fraction: Double
    /// Present only when the factor clearly favored the spot.
    let reason: PlacementReason?

    var contribution: Double { weight * fraction }
}

struct PlacementEvaluation: Sendable {
    let parts: [PlacementScorePart]
    /// 0...100. Never shown to people, only mapped to low, medium, high (spec §31).
    let score: Double

    func part(_ factor: PlacementScorePart.Factor) -> PlacementScorePart? {
        parts.first { $0.factor == factor }
    }

    /// Strongest first. Ties keep factor order, so the list is repeatable.
    var reasons: [PlacementReason] {
        parts.enumerated()
            .filter { $0.element.reason != nil }
            .sorted { $0.element.contribution != $1.element.contribution ? $0.element.contribution > $1.element.contribution : $0.offset < $1.offset }
            .compactMap(\.element.reason)
    }
}

/// Soft preferences among acceptable spots. Each factor is one function in `all`, so adding a criterion means
/// adding one entry here.
enum PlacementScoring {
    typealias Factor = @Sendable (PlacementCandidate, PlacementRoom, SamplerPlacementCriteria) -> PlacementScorePart

    /// A factor is named as a reason only when it earned at least half its credit, so the reasons people read are
    /// ones that actually favored the spot.
    static let reasonMinimumFraction = 0.5

    /// When the input a factor needs is missing (no vents marked, no outline), it gets this neutral share
    /// instead of full or zero credit, so a missing input neither helps nor sinks a spot.
    static let unknownFraction = 0.5

    static let all: [Factor] = [height, supplyDistance, returnPath, centrality, wallClearance, openingClearance, existingSurface, coverage]

    static func evaluate(_ candidate: PlacementCandidate, in room: PlacementRoom, criteria: SamplerPlacementCriteria) -> PlacementEvaluation {
        let parts = all.map { $0(candidate, room, criteria) }
        let totalWeight = parts.reduce(0) { $0 + max($1.weight, 0) }
        let earned = parts.reduce(0) { $0 + max($1.weight, 0) * $1.fraction }
        let score = totalWeight > 0 ? 100 * earned / totalWeight : 0
        return PlacementEvaluation(parts: parts, score: score)
    }

    private static func clamp01(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    private static func part(_ factor: PlacementScorePart.Factor, _ weight: Double, _ fraction: Double, _ reason: PlacementReason?) -> PlacementScorePart {
        let clamped = clamp01(fraction)
        return PlacementScorePart(factor: factor, weight: weight, fraction: clamped, reason: clamped >= reasonMinimumFraction ? reason : nil)
    }

    /// Full credit in the breathing zone, falling linearly to zero at the edge of the acceptable range.
    static let height: Factor = { candidate, _, criteria in
        let height = candidate.heightAboveFloorMeters
        let preferred = criteria.preferredHeightRangeMeters.value
        let acceptable = criteria.acceptableHeightRangeMeters.value
        let weight = criteria.scoreWeights.value.height
        if preferred.contains(height) {
            return part(.height, weight, 1, PlacementReason(kind: .inBreathingZone, valueMeters: height))
        }
        let fraction: Double
        if height < preferred.lowerBound {
            let span = preferred.lowerBound - acceptable.lowerBound
            fraction = span > 0 ? (height - acceptable.lowerBound) / span : 0
        } else {
            let span = acceptable.upperBound - preferred.upperBound
            fraction = span > 0 ? (acceptable.upperBound - height) / span : 0
        }
        return PlacementScorePart(factor: .height, weight: weight, fraction: clamp01(fraction), reason: nil)
    }

    static let supplyDistance: Factor = { candidate, room, criteria in
        let weight = criteria.scoreWeights.value.supplyDistance
        guard let distance = room.nearestSupplyDistance(candidate.position) else {
            return PlacementScorePart(factor: .supplyDistance, weight: weight, fraction: unknownFraction, reason: nil)
        }
        let fullCredit = criteria.supplyDistanceFullCreditMeters.value
        let fraction = fullCredit > 0 ? Double(distance) / fullCredit : 1
        return part(.supplyDistance, weight, fraction, PlacementReason(kind: .awayFromSupplies, valueMeters: Double(distance)))
    }

    static let returnPath: Factor = { candidate, room, criteria in
        let weight = criteria.scoreWeights.value.returnPath
        guard let distance = room.returnPathDistance(candidate.position) else {
            return PlacementScorePart(factor: .returnPath, weight: weight, fraction: unknownFraction, reason: nil)
        }
        let falloff = criteria.returnPathFalloffMeters.value
        let fraction = falloff > 0 ? 1 - Double(distance) / falloff : 0
        return part(.returnPath, weight, fraction, PlacementReason(kind: .onPathTowardReturn, valueMeters: Double(distance)))
    }

    static let centrality: Factor = { candidate, room, criteria in
        let weight = criteria.scoreWeights.value.centrality
        guard let center = room.relativeDistanceFromCenter(candidate.position) else {
            return PlacementScorePart(factor: .centrality, weight: weight, fraction: unknownFraction, reason: nil)
        }
        return part(.centrality, weight, 1 - Double(center.relative), PlacementReason(kind: .nearRoomCenter, valueMeters: Double(center.meters)))
    }

    static let wallClearance: Factor = { candidate, room, criteria in
        let weight = criteria.scoreWeights.value.wallClearance
        guard let distance = room.nearestWallDistance(candidate.position) else {
            return PlacementScorePart(factor: .wallClearance, weight: weight, fraction: unknownFraction, reason: nil)
        }
        let fraction = clearanceFraction(Double(distance), minimum: criteria.minimumDistanceFromWallMeters.value, criteria: criteria)
        return part(.wallClearance, weight, fraction, PlacementReason(kind: .clearOfWalls, valueMeters: Double(distance)))
    }

    /// A room with no scanned door or window has no draft source to keep away from, so the factor earns full
    /// credit without being named as a reason.
    static let openingClearance: Factor = { candidate, room, criteria in
        let weight = criteria.scoreWeights.value.openingClearance
        guard let distance = room.nearestOpeningDistance(candidate.position) else {
            return PlacementScorePart(factor: .openingClearance, weight: weight, fraction: 1, reason: nil)
        }
        let fraction = clearanceFraction(Double(distance), minimum: criteria.minimumDistanceFromDoorOrWindowMeters.value, criteria: criteria)
        return part(.openingClearance, weight, fraction, PlacementReason(kind: .clearOfDoorsAndWindows, valueMeters: Double(distance)))
    }

    /// A small bonus: a sampler on existing furniture needs no stand to carry in.
    static let existingSurface: Factor = { candidate, _, criteria in
        let weight = criteria.scoreWeights.value.existingSurface
        guard candidate.supportingObject != nil else {
            return PlacementScorePart(factor: .existingSurface, weight: weight, fraction: 0, reason: nil)
        }
        return part(.existingSurface, weight, 1, PlacementReason(kind: .onExistingSurface))
    }

    /// With no placed sampler there is nothing to duplicate, so full credit without a reason.
    static let coverage: Factor = { candidate, room, criteria in
        let weight = criteria.scoreWeights.value.coverage
        guard let distance = room.nearestSamplerDistance(candidate.position) else {
            return PlacementScorePart(factor: .coverage, weight: weight, fraction: 1, reason: nil)
        }
        let minimum = criteria.minimumDistanceFromExistingSamplerMeters.value
        let fullCredit = criteria.coverageFullCreditMeters.value
        let fraction = fullCredit > 0 ? (Double(distance) - minimum) / fullCredit : 1
        return part(.coverage, weight, fraction, PlacementReason(kind: .addsCoverage, valueMeters: Double(distance)))
    }

    private static func clearanceFraction(_ distance: Double, minimum: Double, criteria: SamplerPlacementCriteria) -> Double {
        let fullCredit = criteria.clearanceFullCreditMeters.value
        return fullCredit > 0 ? (distance - minimum) / fullCredit : 1
    }
}
