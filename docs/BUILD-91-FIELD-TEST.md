# Build 91 iPad field test

## Owner feedback and acceptance checks

| # | Report | Verification |
|---|---|---|
| 1 | A completed scan asked for another scan. | Keep usable geometry available. A cancelled or failed replacement leaves the previous scan and its decisions available. A position warning explains which actions remain available. |
| 2 | Rejecting a proposed vent made its picture disappear. | The picture stays visible with an X and an accessible rejected label. |
| 3 | Check Pictures took too long. | The automatic people and text checks stop blocking the grid after five seconds. The notice explains incomplete checks, and Done saves the current marks. |
| 4 | Vent proposals were often incorrect. | Measure precision and recall on separate buildings. Review errors on switches, outlets and other vent-like fixtures. |
| 5 | Pictures marked Not a Vent appeared as vent pictures. | Show these pictures under Scan pictures. Preserve the recorded answer for evaluation. |
| 6 | Too many clear pictures were marked to stay. | Compare people and text suggestions with labeled pictures, including photos that should stay. |
| 7 | Not Sure seemed to discard a vent. | Retain one vent with unknown airflow and confirm it survives reopening the room. |
| 8 | Inspect the uploaded basement record. | Use the upload and its matching flight log to reproduce the scan and vent issues. Keep the room as an evaluation case. |
| 9 | First install needs an interactive, design-reviewed tutorial. | Practice scan coverage, a vent decision and a picture decision using examples. Provide Skip and a way to reopen it in Settings. |
| 10 | Check other iPad flows. | Exercise CO2, exports, 3D review, project and room actions, Settings and sync. Record simulator and device results. |

## Independent basement findings

The upload viewer and a flight log from the same iPad identify build 91 and the November 22 basement session.

- The 113-second first capture reached RoomPlan processing and completed. The room binder later kept a mapped world map. The wall-alignment check classified the room as serious, while the floor was within about 3 cm of the model.
- The replacement began and removed the earlier scan as soon as the camera produced data. About four seconds later that replacement failed. The app then recorded the room as unscanned. This is a separate event from the first capture finishing.
- A later 51-second capture completed and also received the wall-alignment warning. The app recorded a Not Sure answer during capture. The final upload viewer shows zero saved vents.
- The lab viewer shows 73 pictures, including 71 scan pictures and two photos labeled Not a vent under Vent answers. One crop looks like a wall switch or cover. The other has a narrow, dark shape with too little visual context to identify confidently. The flight log records four rejected answers. The uploaded subset cannot establish the detector's overall accuracy.

The raw flight log, home imagery and room identifiers stay outside the repository.

## Detector evidence

The first shipped vent detector and the current detector were trained on generated pictures. Claude's review of an earlier real-scan benchmark found 3 of 73 labeled sightings for the first model, 18 for the second and 26 for the current model, at a box overlap cutoff of 0.5. Those sightings covered six vents in one home. The three checkpoints are available in the history of the bundled model. [Vent detector history and evaluation](VENT-DETECTOR.md)

Claude's separate review of the basement candidate log traced all four recorded rejections to rectangle-only suggestions ranked low. It also found that the trained detector saw a duct register that did not make it through placement. The acceptance checks should measure the model's boxes, the rectangle suggestions, and the final offered list on the same real frames.

Use labeled generated photos to smoke-test people, text, vents and look-alikes. For a vent comparison, label camera frames by building and room, and keep every view of the same physical fixture on the same side of the split. Include distant, partly occluded and slanted vents as well as switches, outlets, lights and blinds. Keep the basement and other owner rooms for evaluation.

### Real reference pictures

I visually checked 12 public photographs and ran the first and bundled Core ML checkpoints on each with the existing detector script, at the app's 0.5 confidence threshold. These photographs give concrete cases to recheck. Several were taken close up or outdoors, and 12 photographs cannot establish accuracy across rooms.

| Photograph | What the two checkpoints did |
| --- | --- |
| [Small vent behind a sign in a motel lobby](https://commons.wikimedia.org/wiki/File:Motel_6_lobby_sign_Streetsboro_OH_March_2022.jpg), Artaxerxes, CC BY-SA 4.0 | Both missed the partly hidden vent. The early one boxed part of the sign. |
| [Slanted view of a fairground duct grille](https://commons.wikimedia.org/wiki/File:OC_Fairground_HVAC_vent.jpg), Eric Polk, CC BY-SA 4.0 | Both boxed the duct grille. |
| [Rectangular ceiling grille](https://commons.wikimedia.org/wiki/File:Ceiling_vent.jpg), Teepetersen, CC BY-SA 4.0 | Both detected the grille. The current one produced several overlapping labels. |
| [Round vent with dust and uneven contrast](https://commons.wikimedia.org/wiki/File:Poussi%C3%A8re_a%C3%A9ration.jpg), Lamiot, CC BY-SA 3.0 | Both detected it, with more than one class assigned. |
| [Clogged grille](https://commons.wikimedia.org/wiki/File:Clogged_ventilation_cover.JPG), Dmitry G, public domain | The early checkpoint detected it. The current one missed it. |
| [Hardware cooling perforations](https://commons.wikimedia.org/wiki/File:Mac_Studio_(2023)_-_detail_of_cooling_airflow_holes_on_rear_side.jpg), Paul Hudson, CC BY 2.0 | The current checkpoint gave two wall-vent boxes. The early one gave none. |
| [Recessed smoke detector in an ornate ceiling](https://commons.wikimedia.org/wiki/File:Firesafetyretrofit_Page_3_Image_0003.jpg), Caroline Alderson, Nick Artim and Rick Allen, public domain | Neither detected a vent. |
| [Grille on masonry](https://commons.wikimedia.org/wiki/File:House_vent.jpg), Michiel1972, CC BY-SA 3.0 | The early checkpoint detected it. The current one missed it. |
| [Round exterior grille](https://commons.wikimedia.org/wiki/File:Air_conditioning_vent.jpg) and [rectangular exterior grille](https://commons.wikimedia.org/wiki/File:Air_conditioning_vent_20160905.jpg), Santeri Viinamäki, CC BY-SA 4.0 | Both checkpoints boxed both grilles, with different labels. |
| [Floor register in carpet](https://commons.wikimedia.org/wiki/File:Floor_Register.jpg), Angelsharum, CC BY-SA 3.0 | Both found the register and assigned wall or fan labels. Neither assigned the floor label. |
| [Wall register above a doorway](https://commons.wikimedia.org/wiki/File:Wall_register.jpg), Tim Evanson, CC BY-SA 2.0 | Both found it and assigned the wall label. |

Use the indoor examples for detection checks and the hardware and smoke detector as look-alikes. For a room-scale benchmark, [3DFacilities](https://zenodo.org/records/3549034) documents color frames and diffuser labels across 110 scanned scenes. The authors ask users to complete their terms-of-use form. It was not used for these results.

## Check Pictures on public photographs

On the Mac, the app's Vision requests ran on 128 COCO photos (61 with a person annotation and 67 without one). The current people rule found 53 of 61 and marked 15 of 67 without a person annotation. Face, hand and body requests alone found 51 of 61 and marked 3 of 67 without a person annotation. Requiring the segmentation flag twice in different orientations found 52 of 61 and marked 13 of 67 without a person annotation. Each change missed additional labeled people. These are general photos and the labels do not cover every incidental person, reflection or partial figure. [COCO128 photos and annotations](https://docs.ultralytics.com/datasets/detect/coco128/)

Among the 61 photos with COCO-Text annotations, 15 had a legible word of at least three letters or digits. The current OCR rule found 7 of those 15 and flagged 8 of the remaining 46. Raising the confidence threshold from 0.3 to 0.5 found the same 7 and flagged 5 of the remaining 46 in this first sample. [COCO-Text annotations](https://bgshih.github.io/cocotext/)

On a separate, fixed sample from the COCO-Text validation split, the existing threshold found readable text in 17 of 24 photos. The 0.5 threshold found 14 of 24. Both left all 24 photos with no text annotations clear. Keep the current threshold because the higher one lost three legible cases and removed zero flags in this sample.

## Upload confirmation

The LabKey viewer displayed the build 91 room and its 73 uploaded pictures. The iPad's matching flight log also recorded successful upload batches. The client waits for server replies before counting a photo as received. The Studio ran 42 tests against simulated replies, including accepted uploads, interrupted uploads, refused files and retry handling.
