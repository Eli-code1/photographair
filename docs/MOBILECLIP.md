# MobileCLIP in Indoor Air Mapper

Task 52. Indoor Air Mapper (published as PhotographAir) is a university research app. It uses Apple's MobileCLIP-S2 image model to judge the pictures of vent candidates.

## What the model does in the app

The vent detection keeps one small picture per candidate (task 18). Once per picture, off the main thread, the app gives the center square of that picture, at 256 by 256, to the image model. The model returns 512 numbers.

The app compares those numbers with the numbers of 34 short texts, the prompts:

- 11 prompts describe vents, for example "a photo of a floor register".
- 23 prompts describe other things, for example "a photo of a framed picture on a wall". Four of them (task 57) are look-alikes with slots or louvers: a troffer light, a linear ceiling light, a ceiling speaker, a paper towel dispenser.

The comparison works as CLIP does: the cosine with every prompt, a softmax at a temperature of 50 (task 57; CLIP's own is 100), and the shares of the vent prompts summed. The result is the look, a number from 0 to 1 (`HVACPictureLookScore` in the package).

The look adds points to the candidate's score, `looksLikeAVent` in the score's components:

- No points at a look of 0.55.
- Above it, points for rise evenly to 25 at 0.93 and above.
- Below it, points against rise evenly to 25 at 0.19 and below.

Task 57 set these numbers at the temperature of 50, on the owner's 77 candidate pictures and on the synthetic set of 35 pictures: the zero where vents and junk separate best, all points against at the junk median, all points for at the vent median (task-57-report.md).

Nothing else is removed by the look. The rest still counts as before: the location, the size, the grille, the labels and colors of tasks 40 and 41, and the likeness to the user's answers.

The look is kept with the revision of the prompt vectors that made it (`ventLookRevision`). When the list is opened, a look without a revision or of another revision is made again with the prompts the app carries. The look is kept with the picture's info and with the candidate in `hvac-candidates.json` (version 2), and with each answer in `hvac-answers.json` (version 2 added it; the file on the iPad is at version 3 now, the exported one stays at 1). It goes into the export as `ventLook`, as a number, never as a percent. A file written before is read as it is; its pictures get a look when the vent list is opened.

No user screen says anything about the look (task 66). Its reasons, "Looks like an air vent" or "Unlike an air vent" when the look gives enough points one way, are read in Settings, Diagnostics, "Candidate reasons", and in the flight recorder.

When the model or the prompt vectors cannot be loaded, the flight recorder says so once. The app goes on without the look, and the candidates rank as before.

The model is loaded once, the first time a picture is judged, and kept for the life of the app. Core ML chooses where it runs (the compute units are left to Core ML's default). The model is an ML program of specification 6, which Core ML runs from iOS 15 on. The app needs iPadOS 18, so every iPad the app supports runs it, the iPad Pro 11-inch 2nd generation (A12Z) included.

The device self test `hvac` prints the milliseconds per picture and the load time (`hvac ventLook` and `hvac ventLookProbe`).

## What ships in the app

- `IndoorAirMapper/Resources/mobileclip_s2_image.mlpackage`: Apple's MobileCLIP-S2 image model, unchanged, 71.7 MB. Xcode compiles it into the app.
- `IndoorAirMapper/Resources/MobileCLIPPrompts.json`: the prompt texts, their class (`vent` or `notAVent`), and their 512 numbers each, of length 1. It also gives the model name and the revision: the text model they came from and the prompt list (`text-<12 hex digits of the weights>-prompts-<8 hex digits of the list>`). A new list is a new revision, so the stored looks are made again.
- `IndoorAirMapper/Resources/MobileCLIP-LICENSE_MODELS.txt` and `MobileCLIP-LICENSE.txt`: the two license texts that Settings shows.

## What does not ship

- The text model (`mobileclip_s2_text.mlpackage`, 126.9 MB). The prompts are fixed, so their numbers are made once on a Mac. The text model is not in the repository or the app.
- The owner's pictures, labels, and measurements. They are not in the repository or the app.

The model and the pictures it reads stay on the iPad: the model runs on the device. The look it gives does leave: it is saved as `ventLook` in exports (hvac-answers.json), and it goes to the lab, after a yes, in hvac-candidates.json and the sidecars of answered pictures. The look is never a label, a filter or a training target for the lab's own vent detector: only a person's answers are. The privacy manifest is unchanged.

The weights license allows use "exclusively for Research Purposes" (legal-review-2026-11-16-mobileclip.md in the controller's folder). TestFlight to the lab, its collaborators and study participants fits it. A public App Store release needs the university's legal office to agree first; until then a store build leaves the model out (the app runs without it, with the rules for no look).

## The license and its duties

- **The model weights** are under the Apple Machine Learning Research Model License Agreement (`LICENSE_MODELS` of apple/ml-mobileclip). It allows use, copying, and distribution only for Research Purposes: non-commercial scientific research and academic development. It excludes commercial use and product development. The owner decided to use the model knowing this, because PhotographAir is a university research app. A commercial use of the app would need another decision.
- **Its duties when the model is passed on, as the app does:**
  - A copy of the agreement: Settings, Acknowledgements shows it in full.
  - The attribution notice, word for word: "Apple Machine Learning Research Model is licensed under the Apple Machine Learning Research Model License Agreement." Settings, Acknowledgements shows it.
  - Model Derivatives must be identified. The app ships the image model unchanged, without retraining or other changes. The prompt vectors are outputs of the unchanged text model, not a changed model.
  - Apple's name may not be used to endorse or promote the app.
- **The code of apple/ml-mobileclip** is under the MIT License, Copyright 2024 Apple Inc. Settings, Acknowledgements shows that notice. The Mac program that makes the prompt vectors uses Apple's tokenizer from the ios_app of that repository.
- **The tokenizer files** (`CLIPTokenizer.swift`, `GPT2ByteEncoder.swift`, `Utils.swift` in `Scripts/MobileCLIPPrompts/`) carry Hugging Face copyright headers. They are under the Apache License 2.0 of swift-coreml-transformers, as Apple's ios_app lists them; its `ACKNOWLEDGEMENTS` file is kept next to them. They are in the Mac program only and are not in the app, so Settings shows the MIT notice of Apple's code and not the Apache text.

## How to rebuild the prompt vectors

Needed after any change to `Scripts/MobileCLIPPrompts/prompts.json`. A package test checks that the shipped file has exactly the prompts of that list, in its order.

1. Get the text model `mobileclip_s2_text.mlpackage` (Hugging Face, apple/coreml-mobileclip) and a clone of apple/ml-mobileclip, outside the repository.
2. Build the Mac program:

   ```
   swiftc -O -o /tmp/make-prompt-vectors Scripts/MobileCLIPPrompts/*.swift
   ```

3. Run it from the repository root:

   ```
   /tmp/make-prompt-vectors Scripts/MobileCLIPPrompts/prompts.json \
       <path>/mobileclip_s2_text.mlpackage \
       <path>/ml-mobileclip/ios_app/MobileCLIPExplore/Resources \
       IndoorAirMapper/Resources/MobileCLIPPrompts.json
   ```

   The third argument is the folder with `clip-vocab.json` and `clip-merges.txt`. The program takes a few seconds.

4. Run the package tests, and measure again before shipping. The points of the look were set on 77 pictures of two buildings and the synthetic set (task 57). A change of the temperature alone does not change the revision: change the prompt list or the revision with it, or the stored looks stay those of the old temperature. A new prompt can move real vents, as "a photo of a smoke detector" did with one ceiling vent there.
