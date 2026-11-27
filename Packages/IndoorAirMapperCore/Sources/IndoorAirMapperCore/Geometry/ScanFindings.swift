import Foundation

/// How much a finding of the check weighs.
public enum ScanFindingKind: String, Codable, Sendable, CaseIterable {
    /// The scan can be used as it is. Nothing is asked of the user.
    case small
    /// What is placed with the camera could land in the wrong place, or the check could not
    /// say that it will not.
    case serious
}

/// One thing the check of a scan or a position check found.
///
/// The owner: "if there are yellow errors that aren't that big of a deal like the wall off
/// can we please have save be the default and not freak out users if it's not that big of a
/// problem". So every finding has a kind, and only a serious one is shown as something to
/// act on. A finding is small only when the walls pass: the walls are what holds the
/// positions in place.
public enum ScanFinding: String, Codable, Sendable, CaseIterable {
    /// The walls of the room model are not where the camera finds them: the room model is
    /// turned or shifted.
    case wallsDoNotMatch
    /// Too little of the walls was seen to say anything.
    case wallsNotChecked
    /// Walls on one side only were seen. A shift along them cannot be seen on them.
    case wallsOnOneSideOnly
    case noDepthData
    /// The iPad lost its place in the room at the end of the scan, so the check did not run.
    case placeLostAtTheEnd
    case simulatedCapture

    /// One wall direction has less than its share on its walls while the walls opposite and
    /// everything else agree: things stand in front of it, or it has glass or slats that the
    /// room model does not know (`ScanAlignmentCheck.excused`).
    case clutteredWall
    /// A wall direction had too few samples to be judged while the others are fine.
    case wallHardlySeen
    /// The floor was found at another height than the floor of the room model.
    case floorHeightDoesNotMatch
    case floorNotJudged
    case noFloorInModel
    /// Of a position check: the floor is not where the check of the scan found it.
    case floorHeightChanged

    /// No default: a new finding without a kind does not compile.
    public var kind: ScanFindingKind {
        switch self {
        case .wallsDoNotMatch, .wallsNotChecked, .wallsOnOneSideOnly, .noDepthData, .placeLostAtTheEnd, .simulatedCapture,
             .floorHeightChanged:
            return .serious
        case .clutteredWall, .wallHardlySeen, .floorHeightDoesNotMatch, .floorNotJudged, .noFloorInModel:
            return .small
        }
    }
}

/// A band of heights with the samples in it, for the recording.
public struct ScanHeightBand: Equatable, Sendable {
    /// The lower edge of the band, as a height over the floor of the room model.
    public var fromMeters: Double
    public var count: Int

    public init(fromMeters: Double, count: Int) {
        self.fromMeters = fromMeters
        self.count = count
    }
}

/// The one place that says what a check found and how much it weighs.
public enum ScanFindings {
    /// The table of reasons. No default: a new reason without a finding does not compile.
    ///
    /// While the walls do not pass, nothing is small: a floor that does not match next to
    /// walls that could not be checked leaves the scan unchecked.
    public static func finding(for reason: ScanAlignmentReason, wallsPass: Bool) -> ScanFinding {
        switch reason {
        case .wallsDoNotMatch:
            // With walls that pass by the rule of today, what failed was one wall direction
            // that the rule of today excuses.
            return wallsPass ? .clutteredWall : .wallsDoNotMatch
        case .floorHeightDoesNotMatch:
            return wallsPass ? .floorHeightDoesNotMatch : .wallsNotChecked
        case .floorHeightChanged:
            // Serious whatever the walls say: walls do not show a shift in height.
            return .floorHeightChanged
        case .tooFewFloorSamples:
            return wallsPass ? .floorNotJudged : .wallsNotChecked
        case .noFloorInModel:
            return wallsPass ? .noFloorInModel : .wallsNotChecked
        case .tooFewWallSamples:
            return .wallsNotChecked
        case .tooFewWallDirections:
            return .wallsOnOneSideOnly
        case .noDepthData:
            return .noDepthData
        }
    }

    public static func finding(for reason: ScanAlignmentNotCheckedReason) -> ScanFinding {
        switch reason {
        case .frameNotHeld:
            return .placeLostAtTheEnd
        case .simulatedCapture:
            return .simulatedCapture
        }
    }

    /// Serious as soon as one finding is. Nil without findings.
    public static func kind(of findings: [ScanFinding]) -> ScanFindingKind? {
        guard !findings.isEmpty else { return nil }
        return findings.contains { $0.kind == .serious } ? .serious : .small
    }

    /// Whether the walls of a stored result pass by the rule of today, from its numbers.
    public static func wallsPassToday(_ result: ScanAlignmentResult) -> Bool {
        let upright = Double(result.sampleCount + result.facingNoWallCount)
        let mostFaceNoWall = upright > 0
            && Double(result.facingNoWallCount) / upright > ScanAlignmentConstants.largestShareFacingNoWall
        return result.ruleVersion >= ScanAlignmentConstants.ruleVersion
            && result.depthSampleCount > 0
            && result.sampleCount >= ScanAlignmentConstants.minimumSampleCount
            && !mostFaceNoWall
            && ScanAlignmentCheck.wallsPass(
                comparedCount: result.sampleCount, agreeingCount: result.agreeingCount,
                medianDistanceMeters: result.medianDistanceMeters
            )
            && result.wallDirectionCount >= ScanAlignmentConstants.minimumWallDirections
            && !result.directions.isEmpty
            && ScanAlignmentCheck.directionsPass(
                result.directions, by: .ofToday, floorDisagrees: ScanAlignmentCheck.floorDisagreesToday(result)
            )
    }

    /// What the numbers of a result say by the rule of today. Works for files of every age:
    /// a scan that was called suspect for one wall or for its floor, with walls that pass
    /// today, has small findings today.
    ///
    /// `wallsPass` is given by the check itself for a result it has just made, with the rule
    /// it judged by. Without it the walls are judged from the numbers by the rule for a scan.
    public static func today(
        of result: ScanAlignmentResult,
        notChecked: ScanAlignmentNotCheckedReason? = nil,
        wallsPass known: Bool? = nil
    ) -> [ScanFinding] {
        if let notChecked {
            return [finding(for: notChecked)]
        }
        // Audit GEOM-7: a stored result whose walls could not hold the position keeps its finding. Its
        // `wallDirectionCount` counts directions more than 15 degrees apart, while the check asks for two at least 45
        // degrees apart, so reading the walls again from the numbers could call them passing.
        if known == nil, result.verdict != .aligned, let reason = result.reason,
           [ScanAlignmentReason.tooFewWallDirections, .tooFewWallSamples, .noDepthData].contains(reason) {
            return [finding(for: reason, wallsPass: false)]
        }
        let wallsPass = known ?? wallsPassToday(result)
        guard wallsPass else {
            if result.verdict != .aligned, let reason = result.reason {
                return [finding(for: reason, wallsPass: false)]
            }
            if result.verdict == .aligned {
                // Called aligned by an older rule. What its numbers are worth today:
                return [ScanAlignmentCheck.verdictToday(of: result) == .suspect ? .wallsDoNotMatch : .wallsNotChecked]
            }
            return [.wallsNotChecked]
        }
        var findings: [ScanFinding] = []
        if result.reason == .floorHeightChanged {
            // The walls pass and the floor has moved since the scan. Nothing else matters.
            return [.floorHeightChanged]
        }
        // A result the check has just made was judged with its samples: what it marks stands.
        // A stored file is judged again from its numbers (task 91).
        let directions = known != nil ? result.directions : ScanAlignmentCheck.directionsJudged(
            result.directions, by: .ofToday, floorDisagrees: ScanAlignmentCheck.floorDisagreesToday(result)
        )
        if result.directions.contains(where: \.isCluttered) || directions.contains(where: \.isCluttered) {
            findings.append(.clutteredWall)
        }
        if result.wallDirectionsHardlySeenCount > 0 {
            findings.append(.wallHardlySeen)
        }
        if result.reason == .noFloorInModel {
            findings.append(.noFloorInModel)
        } else if !ScanAlignmentCheck.floorCountsToday(result) {
            findings.append(.floorNotJudged)
        } else if ScanAlignmentCheck.floorDisagreesToday(result) {
            // A floor taken from steps going down by a build before task 91 agrees today.
            findings.append(.floorHeightDoesNotMatch)
        }
        return findings
    }

    /// Task 125: how many wall directions are excused as cluttered, as the file marks them or
    /// as the rule of today judges a stored file again (`today`).
    public static func clutteredWallCount(of result: ScanAlignmentResult) -> Int {
        let judged = ScanAlignmentCheck.directionsJudged(
            result.directions, by: .ofToday, floorDisagrees: ScanAlignmentCheck.floorDisagreesToday(result)
        )
        return zip(result.directions, judged).filter { $0.isCluttered || $1.isCluttered }.count
    }

    public static func kindToday(of result: ScanAlignmentResult, notChecked: ScanAlignmentNotCheckedReason? = nil) -> ScanFindingKind? {
        kind(of: today(of: result, notChecked: notChecked))
    }

    /// Whether the scan can be used as it is, by the rule of today: it was called aligned,
    /// or it has small findings only.
    ///
    /// A file called suspect that has no finding today passes too: build 96 and earlier took
    /// steps going down for the floor and called the floor off (task 91), and today that floor
    /// agrees.
    public static func passesToday(_ result: ScanAlignmentResult, notChecked: ScanAlignmentNotCheckedReason? = nil) -> Bool {
        guard notChecked == nil else { return false }
        let findings = today(of: result)
        return result.verdict == .aligned || kind(of: findings) == .small || (result.verdict == .suspect && findings.isEmpty)
    }
}
