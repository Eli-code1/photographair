import Foundation

/// Task 56, the owner: "no need for as much wording about why a vent is selected". The details of a
/// candidate fold its reasons under "Why": at most three short noun phrases, the strongest for
/// and against by the size of their points in the score. Information only (task 39): the points
/// themselves stay in the files for the researchers.
public enum HVACCandidateWhy {
    public static let title = "Why"
    /// The controller's choice (task 56): three lines at most.
    public static let maximumReasons = 3

    public static let steady = "Steady over time"
    public static let seenOften = "Seen many times"
    public static let onTheCeiling = "On the ceiling"
    public static let highInAWall = "High in a wall"
    /// The brief's own words, six of them.
    public static let atPictureHeight = "In a wall at picture height"
    public static let onTheFloor = "On the floor"
    public static let onFurniture = "On furniture"
    public static let ventSized = "The size of a vent"
    public static let grilleSeen = "Grille pattern seen"
    public static let looksLikeAPicture = "Looks like a picture"
    public static let manyColors = "Many colors"
    public static let framed = "Has a border like a picture"
    public static let looksLikeAnAirVent = "Looks like an air vent"
    public static let unlikeAnAirVent = "Unlike an air vent"
    public static let flat = "Flat on its surface"
    public static let verySmall = "Very small"
    public static let ceilingTile = "Like a ceiling tile"
    public static let likeYourAnswers = "Like your earlier answers"
    public static let unlikeYourAnswers = "Unlike your earlier answers"
    public static let likeAVentYouConfirmed = "Like a vent you confirmed"
    public static let unlikeVentsYouConfirmed = "Unlike vents you confirmed"
    /// Task 60: the trained detector's points (`ventDetector`), only ever for.
    public static let seenByTheVentDetector = "Seen by the vent detector"
    /// Task 67: kept on its wall although a furniture box reaches it.
    public static let behindFurniture = "Behind furniture"

    /// Every reason a candidate can show, for the message table.
    public static let allReasons = [
        steady, seenOften, onTheCeiling, highInAWall, atPictureHeight, onTheFloor, onFurniture, ventSized, grilleSeen,
        looksLikeAPicture, manyColors, framed, looksLikeAnAirVent, unlikeAnAirVent, flat, verySmall, ceilingTile,
        likeYourAnswers, unlikeYourAnswers, likeAVentYouConfirmed, unlikeVentsYouConfirmed, seenByTheVentDetector,
        behindFurniture,
    ]

    /// The strongest reasons first; ties go to the component's name, so the order never jumps.
    /// Every rectangle gets the points of `rectangleDetection`, so it says nothing about this one.
    /// Task 67: a wall vent the furniture rule let through (`HVACCandidatePlace.isBehindFurniture`)
    /// says "Behind furniture" first, then its strongest reasons, three lines in all.
    public static func reasons(for score: HVACCandidateScore, isBehindFurniture: Bool = false) -> [String] {
        guard isBehindFurniture else { return reasons(for: score) }
        return [behindFurniture] + reasons(for: score).filter { $0 != behindFurniture }.prefix(maximumReasons - 1)
    }

    public static func reasons(for score: HVACCandidateScore) -> [String] {
        let ranked = score.components
            .filter { $0.value != 0 }
            .sorted { abs($0.value) != abs($1.value) ? abs($0.value) > abs($1.value) : $0.key < $1.key }
        var reasons: [String] = []
        for (key, points) in ranked {
            guard let reason = reason(key, points: points), !reasons.contains(reason) else { continue }
            reasons.append(reason)
            if reasons.count == maximumReasons { break }
        }
        return reasons
    }

    /// The scorer's component names (`HVACCandidateScorer`). A name without words is left out.
    private static func reason(_ key: String, points: Int) -> String? {
        let isFor = points > 0
        switch key {
        case "stableOverTime": return steady
        case "seenOften": return seenOften
        case "ceilingLocation": return onTheCeiling
        case "highWallLocation": return highInAWall
        case "middleOfWall": return atPictureHeight
        case "onFloor": return onTheFloor
        case "furnitureHeightSurface": return onFurniture
        case "plausibleDimensions": return ventSized
        case "grilleStructure": return grilleSeen
        case "looksLikePicture": return looksLikeAPicture
        case "manyColors": return manyColors
        case "framedPicture": return framed
        case "looksLikeAVent": return isFor ? looksLikeAnAirVent : unlikeAnAirVent
        case "planeAgreement": return flat
        case "tooSmall": return verySmall
        case "ceilingTile": return ceilingTile
        case "learnedFromAnswers": return isFor ? likeYourAnswers : unlikeYourAnswers
        case "likenessToAnswers": return isFor ? likeAVentYouConfirmed : unlikeVentsYouConfirmed
        case "ventDetector": return isFor ? seenByTheVentDetector : nil
        default: return nil
        }
    }
}
