import Foundation

/// One word box Vision found, reduced at once to what the rule needs. The words themselves are not
/// kept: this holds a number of letters and digits, so it can't be stored, logged or sent by mistake.
public struct PictureTextBox: Sendable, Equatable {
    public let confidence: Float
    public let lettersAndDigits: Int

    public init(confidence: Float, recognized: String) {
        self.confidence = confidence
        self.lettersAndDigits = recognized.filter { $0.isLetter || $0.isNumber }.count
    }
}

/// The owner, 2026-10-31: private information in pictures, not only people. When a picture has
/// readable text, a person looks at it before it can go.
///
/// The rule was chosen before anything was measured, and must not be tuned to the owner's rooms
/// (CLAUDE.md). It is cautious on purpose, like the people check: a picture held back by mistake
/// costs one tap, one sent by mistake costs someone's privacy.
/// - One word box is enough. A door name, a badge or a sticky note with a password is often a
///   single box, so asking for two or more would let exactly those through.
/// - `minimumConfidence` is 0.3, the people check's value: low, because far away and slanted text,
///   which a person can still make out, comes back with a low confidence.
/// - `minimumLettersAndDigits` is 3. It leaves out the lone marks and short pairs that the slats of
///   a vent or a blind can look like ("||", "I-1"), which say nothing about anyone. A shorter name,
///   such as one in two Chinese characters, can slip under it: the person's look is the backstop.
///
/// The count is the fullest of the three looks, not their sum: the same words seen in two turns are
/// still the same words.
public enum PictureTextRule {
    public static let minimumConfidence: Float = 0.3
    public static let minimumLettersAndDigits = 3

    public static func counts(_ box: PictureTextBox) -> Bool {
        box.confidence >= minimumConfidence && box.lettersAndDigits >= minimumLettersAndDigits
    }

    /// The number of word boxes that count, in the look that found the most. More than zero means
    /// the picture has text.
    public static func wordBoxCount(inLooks looks: [[PictureTextBox]]) -> Int {
        looks.map { $0.filter(counts).count }.max() ?? 0
    }
}
