import Foundation
import simd

/// Task 66, point 3. The owner: "it is really hard for users to tell what type of vent it is." The
/// type is asked as one question with four answers and a picture each. Only out or in changes
/// anything downstream: the airflow treats a return and an exhaust alike, and only a supply blows.
///
/// Design A (review D, I13): three tiles are asked, "Air comes out", "Air goes in", "Not sure".
/// "The system is off" is no longer asked (the room form records whether the heating runs); a
/// file that holds it still reads, and it opens as Not sure. The raw values stay as they were.
public enum VentAirAnswer: String, Codable, Sendable, CaseIterable {
    case airComesOut, airGoesIn, cannotTell, systemOff

    /// The tiles of the question, in their order.
    public static let asked: [VentAirAnswer] = [.airComesOut, .airGoesIn, .cannotTell]

    /// What a tile shows for this answer: an older "system is off" shows as Not sure.
    public var shown: VentAirAnswer { self == .systemOff ? .cannotTell : self }
}

/// The texts of the question (`AppMessage.ventAirQuestion`).
public enum VentAirQuestionText {
    public static let question = "Does air come out of it, or go in?"
    /// The finer type, folded under the answer and never required.
    public static let more = "More"

    public static func title(_ answer: VentAirAnswer) -> String {
        switch answer {
        case .airComesOut: return "Air comes out"
        case .airGoesIn: return "Air goes in"
        case .cannotTell, .systemOff: return AppWords.notSure
        }
    }
}

/// What the person chose: one of the four answers, and a finer type from "More" when they want one.
public struct VentAirChoice: Equatable, Sendable {
    public var answer: VentAirAnswer?
    /// From "More". Nil unless chosen; it then wins over the answer's own type.
    public var moreType: HVACType?

    /// Design A: the answer was put there by the app from the place and the shape (the suggested
    /// tile), not chosen by the person. A later suggestion may move it; a choice never.
    public private(set) var isPreselected = false

    public init(answer: VentAirAnswer? = nil, moreType: HVACType? = nil) {
        self.answer = answer
        self.moreType = moreType
    }

    /// Design A (review D, I14): the suggested tile is chosen for the person until they choose one.
    /// Nothing happens to a choice they made or to a stored vent's answer.
    public mutating func preselect(_ likely: VentAirAnswer?) {
        guard answer == nil || isPreselected, moreType == nil else { return }
        answer = likely
        isPreselected = likely != nil
    }

    /// The answer given in the menu before aiming (the same three answers), as the form opens.
    public static func chosenBeforeAiming(_ type: HVACType) -> VentAirChoice {
        type == .unknown ? VentAirChoice(answer: .cannotTell) : VentAirChoice(type: type, answer: nil)
    }

    /// A stored vent opens with its answer. A vent stored before the question has its type only:
    /// the answer is read from it, and "More" keeps a type the answer alone would not give.
    public init(type: HVACType, answer: VentAirAnswer?) {
        let read = answer?.shown ?? VentAirAnswerRule.answer(for: type)
        self.answer = read
        moreType = VentAirAnswerRule.storedType(answer: read, shape: .rectangle) == type ? nil : type
    }

    /// The type to store. `shape`: the shape the app saw it as, rectangle when it knows none.
    public func storedType(shape: HVACCandidateShape) -> HVACType {
        moreType ?? VentAirAnswerRule.storedType(answer: answer, shape: shape)
    }

    /// A new answer keeps a finer type only when that type fits it.
    public mutating func choose(_ newAnswer: VentAirAnswer) {
        answer = newAnswer
        isPreselected = false
        if let moreType, !VentAirAnswerRule.fits(moreType, newAnswer) { self.moreType = nil }
    }

    /// A finer type that says the other way changes the answer to agree with it.
    public mutating func chooseMore(_ type: HVACType) {
        moreType = type
        isPreselected = false
        if let answer, VentAirAnswerRule.fits(type, answer) { return }
        answer = VentAirAnswerRule.answer(for: type) ?? .cannotTell
    }
}

public enum VentAirAnswerRule {
    /// Heights of a hand-placed vent on a wall, the controller's choice of task 66: below this the
    /// vent is low on the wall.
    public static let lowerWallBelowMeters: Float = 0.6
    /// Above this it is high on the wall.
    public static let upperWallAboveMeters: Float = 1.8

    /// The type a menu answer before aiming starts the vent with.
    public static func typeBeforeAiming(_ answer: VentAirAnswer) -> HVACType {
        storedType(answer: answer, shape: .rectangle)
    }

    /// "Not sure" (and an older "The system is off") store type unknown.
    /// "Air goes in" is a return, or an exhaust when the app saw a fan.
    public static func storedType(answer: VentAirAnswer?, shape: HVACCandidateShape) -> HVACType {
        switch answer {
        case .airComesOut: return .supply
        case .airGoesIn: return shape == .fan ? .exhaust : .returnAir
        case .cannotTell, .systemOff, nil: return .unknown
        }
    }

    /// The answer a stored type stands for. Nil for unknown, which says nothing of the air.
    public static func answer(for type: HVACType) -> VentAirAnswer? {
        switch type {
        case .supply: return .airComesOut
        case .returnAir, .exhaust: return .airGoesIn
        case .unknown: return nil
        }
    }

    static func fits(_ type: HVACType, _ answer: VentAirAnswer) -> Bool {
        switch type {
        case .supply: return answer == .airComesOut
        case .returnAir, .exhaust: return answer == .airGoesIn
        case .unknown: return answer == .cannotTell || answer == .systemOff
        }
    }

    /// The answer outlined as likely, never chosen for the person. From where the vent is and the
    /// shape it was seen as: a ceiling or high wall diffuser and a floor register blow air out, a
    /// low wall grille and a ceiling fan take it in. Without either, the suggested type of task 19
    /// decides; nil outlines nothing.
    public static func likely(surface: HVACSurfaceContext, shape: HVACCandidateShape, suggestedType: HVACType? = nil) -> VentAirAnswer? {
        if shape == .fan { return .airGoesIn }
        if surface == .floor || shape == .floor { return .airComesOut }
        if surface == .lowerWall { return .airGoesIn }
        let isDiffuser = shape == .square || shape == .round || shape == .slot
        if isDiffuser, surface == .ceiling || surface == .upperWall { return .airComesOut }
        return suggestedType.flatMap(answer(for:))
    }

    /// Where a vent placed by hand is, from the way its surface faces and its height above the
    /// floor. Unknown when either is missing for a wall.
    public static func surface(normal: SIMD3<Float>?, heightAboveFloorMeters: Float?) -> HVACSurfaceContext {
        guard let normal, simd_length(normal) > 0 else { return .unknown }
        let up = simd_normalize(normal).y
        if up < -0.7 { return .ceiling }
        if up > 0.7 { return .floor }
        guard let height = heightAboveFloorMeters, height.isFinite else { return .unknown }
        if height < lowerWallBelowMeters { return .lowerWall }
        if height > upperWallAboveMeters { return .upperWall }
        return .unknown
    }

    /// The likely answer of a vent that is not a candidate (placed by hand, or opened in its
    /// details): from its facing and its height above the floor of the room model.
    public static func likely(position: SIMD3<Float>, normal: SIMD3<Float>?, floorY: Float?) -> VentAirAnswer? {
        likely(surface: surface(normal: normal, heightAboveFloorMeters: floorY.map { position.y - $0 }), shape: .rectangle)
    }
}
