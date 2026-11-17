# MobileCLIP is no longer in the app

From build 88 on, PhotographAir no longer carries Apple's MobileCLIP-S2 image model (task b104).

Why: the license of the model's weights allows use "exclusively for Research Purposes" and excludes product development and use in any commercial product or service. PhotographAir is going to the public App Store, so the owner took the model out to stay clearly on the good side of that license. The reasoning is in the legal memo, `legal-review-2026-11-16-mobileclip.md` in the controller's folder (`.superpowers/sdd/2026-09-27-indoor-air-mapper/`).

What changed:

- The app has no model, no prompt vectors and no MobileCLIP license texts, and the Mac program that made the prompt vectors is gone from the repository.
- A candidate's picture gets no look any more (`ventLook` stays empty). Vent finding goes on with Apple's rectangle search, the trained vent detector and the other points of the scorer, and the sure and likely outline rules take the paths they always had for a candidate with no look (docs/VENT-DETECTOR.md). Their numbers are unchanged until a replacement is measured.
- Settings, Acknowledgements no longer has the MobileCLIP sections. The privacy policy no longer names the model.
- Files of build 87 and before still open and export as they are: a candidate, a picture or an answer that has a `ventLook` keeps it (docs/EXPORT-FORMAT.md), and the scorer still counts it for that candidate.

The old note on how the model ran, its prompts and its numbers is in the history of this file (build 87 and before).
