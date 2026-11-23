import Foundation

/// Task b119: a candidate answered Not a Vent stays where it was in the list, its picture crossed
/// out, so the answer is plain to see and Bring Back is right there. Eli, build 91 (2026-11-22):
/// "Rejected vent images should remain visible with an X." Before, the row left its place for the
/// folded Others group and its picture went.
public struct HVACRejectedInPlace: Equatable, Sendable {
    public enum Section: Equatable, Sendable { case likely, lessLikely }

    public struct Place: Equatable, Sendable {
        public var section: Section
        public var index: Int
    }

    /// By candidate, where its row was when it was answered.
    public private(set) var places: [UUID: Place] = [:]

    public init() {}

    /// Before the answer is saved: where the row is now.
    public mutating func remember(_ candidateID: UUID, in list: HVACCandidateList) {
        if let index = list.likely.firstIndex(where: { $0.id == candidateID }) {
            places[candidateID] = Place(section: .likely, index: index)
        } else if let index = list.lessLikely.firstIndex(where: { $0.id == candidateID }) {
            places[candidateID] = Place(section: .lessLikely, index: index)
        }
    }

    /// Bring Back: the row goes where the list puts it.
    public mutating func forget(_ candidateID: UUID) {
        places[candidateID] = nil
    }

    public func contains(_ candidateID: UUID) -> Bool { places[candidateID] != nil }

    /// The list with every row answered Not a Vent here put back at its place.
    public func apply(to list: HVACCandidateList) -> HVACCandidateList {
        var result = list
        for (id, place) in places.sorted(by: { $0.value.index < $1.value.index }) {
            let row: HVACCandidateRow
            if let index = result.likely.firstIndex(where: { $0.id == id && $0.rejectedBefore != nil }) {
                row = result.likely.remove(at: index)
            } else if let index = result.lessLikely.firstIndex(where: { $0.id == id && $0.rejectedBefore != nil }) {
                row = result.lessLikely.remove(at: index)
            } else {
                continue
            }
            switch place.section {
            case .likely: result.likely.insert(row, at: min(place.index, result.likely.count))
            case .lessLikely: result.lessLikely.insert(row, at: min(place.index, result.lessLikely.count))
            }
        }
        return result
    }
}

public extension HVACCandidateList {
    /// Task b119: the list with the rows answered Not a Vent on this screen back at their place.
    func keepingRejectedInPlace(_ places: HVACRejectedInPlace) -> HVACCandidateList {
        places.apply(to: self)
    }
}
