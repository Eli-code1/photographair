import Foundation

/// Task b106 (polish pass): the texts of Review in 3D and the camera screen that were written in the views, so they
/// are checked with every other text (`AppMessage.reviewWords` and `.annotationWords`). Plain, calm, contractions.
public enum ReviewScreenText {
    /// Under "Delete Sampler A1?" or "Delete Supply vent?", in Review in 3D and on the camera screen.
    public static let deleteMessage = "This removes it from the saved room. It can't be undone."
    /// Suggested Spots: Place Here found no surface under the picked spot. A hint, so calm and no red.
    public static let spotHasNothingBelow = "Nothing on the room model is under this spot, so it can't go there. Tap a surface instead."
    /// Suggested Spots: Place Here before a spot is picked.
    public static let pickASpotFirst = "Pick a spot on the room model or in the list first."
    /// A vent's reference picture whose file is gone.
    public static let pictureNotLoaded = "The picture couldn't be loaded."
    /// Under a door's Other Hinge Side and Swing Other Way.
    public static let doorGuessNote = "The scan doesn't show which side the hinges are on or which way the door swings, so the drawing guesses. These buttons change the guess."
    /// Under the position of a sampler or vent placed on the room model.
    public static let placedOnTheModelNote = "Placed on the room model, which gives the height."

    /// Audit REV-12: the room has a scan, but its file couldn't be read (not "No room scan yet").
    public static let scanNotRead = "The room scan couldn't be read"
    public static let scanNotReadDetail = "The room scan couldn't be read, so samplers and vents are shown at their saved positions."
    /// Audit REV-12: annotations.json couldn't be read, so the lists aren't empty, only unknown.
    public static let annotationsNotRead = "The samplers and vents of this room couldn't be read."

    public static var allTexts: [String] {
        [deleteMessage, spotHasNothingBelow, pickASpotFirst, pictureNotLoaded, doorGuessNote, placedOnTheModelNote, scanNotRead, scanNotReadDetail, annotationsNotRead]
    }
}

/// Task b106: the camera screen's photo form.
public enum PhotoFormText {
    /// Only when the photo is saved without where the camera stood.
    public static let poseNotSaved = "The camera position isn't saved with this picture because the iPad wasn't sure where it was in the room."

    /// Review of task 98, minor 6: the camera screen's two messages when no picture could be saved, and VoiceOver's name
    /// for the picture on the photo form, in the app's one word for it (they said "photo" and were typed in the view).
    public static let noPictureTaken = "The camera isn't running, so no picture was taken. Wait until the camera view appears and try again."
    public static let pictureNotEncoded = "The iPad couldn't turn the camera's view into a picture, so nothing was saved. The room is still saved. Try again."
    public static let pictureLabel = "The picture"

    public static var allTexts: [String] { [poseNotSaved, noPictureTaken, pictureNotEncoded, pictureLabel] }
}
