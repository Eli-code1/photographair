import Foundation
import simd

/// Hard limits. A candidate that fails any of them is never suggested. Each rule is one function in `all`, so
/// adding a criterion means adding one entry here.
enum PlacementRejectionRules {
    typealias Rule = @Sendable (PlacementCandidate, PlacementRoom, SamplerPlacementCriteria) -> PlacementRejectionKind?

    static let all: [Rule] = [
        outsideRoom,
        heightOutsideAcceptableRange,
        tooCloseToSupply,
        insideSupplyJet,
        tooCloseToReturn,
        tooCloseToDoorOrWindow,
        tooCloseToWall,
        tooCloseToExistingSampler,
        blockedByObject,
    ]

    /// Every rule the candidate fails, in rule order. Empty means the spot is acceptable.
    static func rejections(for candidate: PlacementCandidate, in room: PlacementRoom, criteria: SamplerPlacementCriteria) -> [PlacementRejectionKind] {
        all.compactMap { $0(candidate, room, criteria) }
    }

    /// Without a floor outline, "inside the room" cannot be checked, so nothing is accepted: a spot the app cannot
    /// place inside the scanned room is not advice worth giving.
    static let outsideRoom: Rule = { candidate, room, _ in
        guard let footprint = room.footprint, footprint.contains(PlacementFootprint.flatten(candidate.position)) else {
            return .outsideRoom
        }
        return nil
    }

    static let heightOutsideAcceptableRange: Rule = { candidate, _, criteria in
        criteria.acceptableHeightRangeMeters.value.contains(candidate.heightAboveFloorMeters) ? nil : .heightOutsideAcceptableRange
    }

    static let tooCloseToSupply: Rule = { candidate, room, criteria in
        guard let distance = room.nearestSupplyDistance(candidate.position) else { return nil }
        return Double(distance) < criteria.minimumDistanceFromSupplyMeters.value ? .tooCloseToSupply : nil
    }

    /// Inside the cone around any discharge direction of any supply, within the jet's reach.
    static let insideSupplyJet: Rule = { candidate, room, criteria in
        let reach = Float(criteria.supplyJetReachMeters.value)
        let cosineLimit = Float(cos(criteria.supplyJetHalfAngleDegrees.value * .pi / 180))
        for supply in room.supplies {
            let offset = candidate.position - supply.position
            let distance = simd_length(offset)
            guard distance > 0, distance <= reach else { continue }
            let direction = offset / distance
            if supply.dischargeDirections.contains(where: { simd_dot(direction, $0) >= cosineLimit }) {
                return .insideSupplyJet
            }
        }
        return nil
    }

    static let tooCloseToReturn: Rule = { candidate, room, criteria in
        guard let distance = room.nearestSinkDistance(candidate.position) else { return nil }
        return Double(distance) < criteria.minimumDistanceFromReturnMeters.value ? .tooCloseToReturn : nil
    }

    static let tooCloseToDoorOrWindow: Rule = { candidate, room, criteria in
        guard let distance = room.nearestOpeningDistance(candidate.position) else { return nil }
        return Double(distance) < criteria.minimumDistanceFromDoorOrWindowMeters.value ? .tooCloseToDoorOrWindow : nil
    }

    static let tooCloseToWall: Rule = { candidate, room, criteria in
        guard let distance = room.nearestWallDistance(candidate.position) else { return nil }
        return Double(distance) < criteria.minimumDistanceFromWallMeters.value ? .tooCloseToWall : nil
    }

    static let tooCloseToExistingSampler: Rule = { candidate, room, criteria in
        guard let distance = room.nearestSamplerDistance(candidate.position) else { return nil }
        return Double(distance) < criteria.minimumDistanceFromExistingSamplerMeters.value ? .tooCloseToExistingSampler : nil
    }

    /// The intake would be inside another piece of furniture, for example a shelf stacked on a table.
    static let blockedByObject: Rule = { candidate, room, _ in
        room.isInsideObject(candidate.position, excluding: candidate.supportingObject?.id) ? .blockedByObject : nil
    }
}
