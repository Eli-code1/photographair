import Foundation

/// Task 147: tapping Sampler on the camera screen asks which sampler first. Each type takes in air its own way (an
/// AerosolSense under the round white cap on top, an Apollo through the grille on its front), so the aim hint is that
/// type's own and the form after the aim starts on it (still changeable there). The answer of the last Sampler tap is
/// only picked out the next time; the question is always asked.
public enum SamplerTypeQuestion {
    public static let question = "Which sampler is it?"

    /// The form's picker's choices, in its order.
    public static let choices = SamplerTypeChoice.allCases

    /// The button's title: the same name as the form's picker shows.
    public static func title(of choice: SamplerTypeChoice) -> String { choice.rawValue }

    /// The answer picked out when the question shows: this visit's last answer, else the type of the sampler placed
    /// last in the room, else the lab's usual sampler.
    public static func preselected(lastAnswer: SamplerTypeChoice?, lastPlacedType: String?) -> SamplerTypeChoice {
        if let lastAnswer { return lastAnswer }
        guard let lastPlacedType else { return SamplerTypeChoice(samplerType: SamplerFormValidator.defaultSamplerType) }
        return SamplerTypeChoice(samplerType: lastPlacedType)
    }

    /// Where to aim for this type: the catalog's hint, the general one for Other.
    public static func aimHint(for choice: SamplerTypeChoice) -> String {
        SamplerCatalog.aimHint(forSamplerType: choice == .other ? nil : choice.rawValue)
    }

    /// The form after the aim: the chosen type, nothing typed. Other starts with an empty type field.
    public static func formValues(for choice: SamplerTypeChoice) -> SamplerFormValues {
        SamplerFormValues(samplerType: choice == .other ? nil : choice.rawValue)
    }

    /// The question and every aim hint, for the message table.
    static var texts: [String] { [question] + choices.map(aimHint(for:)) }
}
