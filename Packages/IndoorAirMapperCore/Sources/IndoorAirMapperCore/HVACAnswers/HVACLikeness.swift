import Foundation

/// A feature print the user answered about.
public struct HVACLikenessReference: Equatable, Sendable {
    /// The candidate the answer was about. A candidate is never compared with its own answer.
    public var candidateID: UUID?
    public var featurePrint: HVACFeaturePrint

    public init(candidateID: UUID?, featurePrint: HVACFeaturePrint) {
        self.candidateID = candidateID
        self.featurePrint = featurePrint
    }
}

/// How like the answers a candidate's picture is.
public struct HVACLikenessResult: Equatable, Sendable {
    /// Distance to the nearest confirmed vent and to the nearest rejected thing. Nil when silent.
    public var nearestFor: Double?
    public var nearestAgainst: Double?
    public var pointsFor: Int
    public var pointsAgainst: Int

    public init(nearestFor: Double?, nearestAgainst: Double?, pointsFor: Int, pointsAgainst: Int) {
        self.nearestFor = nearestFor
        self.nearestAgainst = nearestAgainst
        self.pointsFor = pointsFor
        self.pointsAgainst = pointsAgainst
    }

    public static let silent = HVACLikenessResult(nearestFor: nil, nearestAgainst: nil, pointsFor: 0, pointsAgainst: 0)

    public var points: Int { pointsFor - pointsAgainst }
}

/// Task 41: a candidate whose picture looks like the vents the user confirmed is more likely a
/// vent, one that looks like the things he rejected less likely. Confirmed answers (also a vent
/// added by hand that took the picture the app saw) are references for, rejected ones against.
/// References of other scans of the same room count: a rescan should find its vents again.
public struct HVACLikeness: Equatable, Sendable {
    /// Oldest first, at most `maximumReferencesFor` and `maximumReferencesAgainst`, the newest kept.
    public let referencesFor: [HVACLikenessReference]
    public let referencesAgainst: [HVACLikenessReference]

    public init(log: HVACAnswerLog) {
        var forReferences: [HVACLikenessReference] = []
        var againstReferences: [HVACLikenessReference] = []
        for entry in log.effectiveEntries.sorted(by: { $0.date < $1.date }) {
            guard let print = entry.facts.featurePrint, print.isUsable else { continue }
            let reference = HVACLikenessReference(candidateID: entry.candidateID, featurePrint: print)
            switch entry.outcome {
            case .confirmed: forReferences.append(reference)
            case .rejected: againstReferences.append(reference)
            case .addedByHand, .rejectionTakenBack: break
            }
        }
        referencesFor = Array(forReferences.suffix(HVACPictureLookConstants.maximumReferencesFor))
        referencesAgainst = Array(againstReferences.suffix(HVACPictureLookConstants.maximumReferencesAgainst))
    }

    /// Silent (no points, no distances) without a print, and while fewer than
    /// `minimumReferencesFor` or `minimumReferencesAgainst` comparable references are left once the
    /// candidate's own answer is taken out.
    public func assess(_ print: HVACFeaturePrint?, candidateID: UUID) -> HVACLikenessResult {
        guard let print, print.isUsable else { return .silent }
        func distances(_ references: [HVACLikenessReference]) -> [Double] {
            references.filter { $0.candidateID != candidateID }.compactMap { print.distance(to: $0.featurePrint) }
        }
        let toFor = distances(referencesFor)
        let toAgainst = distances(referencesAgainst)
        guard toFor.count >= HVACPictureLookConstants.minimumReferencesFor,
              toAgainst.count >= HVACPictureLookConstants.minimumReferencesAgainst,
              let nearestFor = toFor.min(), let nearestAgainst = toAgainst.min() else { return .silent }
        return HVACLikenessResult(
            nearestFor: nearestFor,
            nearestAgainst: nearestAgainst,
            pointsFor: Self.points(nearestFor, all: HVACPictureLookConstants.forDistanceForAllPoints, none: HVACPictureLookConstants.forDistanceForNoPoints),
            pointsAgainst: Self.points(nearestAgainst, all: HVACPictureLookConstants.againstDistanceForAllPoints, none: HVACPictureLookConstants.againstDistanceForNoPoints)
        )
    }

    /// All points at `all` or nearer, none at `none` or farther, straight in between.
    static func points(_ distance: Double, all: Double, none: Double) -> Int {
        let share = min(max((none - distance) / (none - all), 0), 1)
        return Int((share * Double(HVACPictureLookConstants.likenessPoints)).rounded())
    }
}

extension HVACAnswerLog {
    /// Task 41: adds the entry and keeps a feature print only where the likeness can use it, in
    /// the newest `maximumReferencesFor` confirmed and `maximumReferencesAgainst` rejected answers.
    /// The answers themselves always stay. This bounds the size of the file.
    public mutating func append(_ entry: HVACAnswerEntry) {
        entries.append(entry)
        // Task 55 (review B, minor 8): only the entries the likeness reads use a place. A rejection
        // taken back, or an answer before "forget", is no reference.
        let references = Set(effectiveEntries.map(\.id))
        var keptFor = 0
        var keptAgainst = 0
        for index in entries.indices.reversed() where entries[index].facts.featurePrint != nil {
            guard references.contains(entries[index].id) else {
                entries[index].facts.featurePrint = nil
                continue
            }
            let keeps: Bool
            switch entries[index].outcome {
            case .confirmed:
                keptFor += 1
                keeps = keptFor <= HVACPictureLookConstants.maximumReferencesFor
            case .rejected:
                keptAgainst += 1
                keeps = keptAgainst <= HVACPictureLookConstants.maximumReferencesAgainst
            case .addedByHand, .rejectionTakenBack:
                keeps = false
            }
            if !keeps { entries[index].facts.featurePrint = nil }
        }
    }
}
