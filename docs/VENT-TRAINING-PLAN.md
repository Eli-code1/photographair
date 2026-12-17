# Vent detector training and evaluation

Written before task 80. Task 80 (build 93) replaced the Create ML detector with RF-DETR Nano, trained on public photos labeled by OWLv2 and checked by eye (docs/VENT-DETECTOR.md, "What the model is"). The labeling, split and measuring rules below still hold; the plan to retrain the Create ML detector does not.

Start with labeled iPad frames from several buildings and retrain the detector the app ships. Keep the model the app ships now as the reference. Measure the model, the rectangle finder, and what the app actually shows. The easiest improvement to measure is better training data with the same detector and app code.

## What the device runs already show

- The build 92 detector reported 30 boxes across 213 sampled frames. The tracker received 24 of those boxes. The rectangle finder reported 771 rectangles. A floor-level fabric label and a dark wall opening that the owner rejected both came from rectangle-only candidates. Comparing models alone would miss that source of false prompts.
- The room's Not Sure mark was recorded. Its candidate came from the trained detector and was seen ten times. The wall check held up placement in 3D. The crop faced down below the inferred ceiling, beyond the distance used for the existing location labels.
- The building T build 79 scan used the same trained model file as build 92. The older record shows detections near both manually placed annotations, with oversized boxes. The two reference crops show grilles on what appear to be panel radiators or convectors. Keep their identity separate from confirmed duct vents. The wider frames include ceiling slots and a square inset for review. The saved frames support a detector comparison. Live box stability requires a device run or denser recordings.
- Reviewers labeled all 17 building T frames and matched seven views to one likely linear ceiling diffuser. They kept recessed fittings and radiator grilles uncertain for duct-vent scoring. The bundled detector returned zero boxes above the app's cutoff across the 17 frames. A separate replay of today's list rules set aside the three high-confidence historical candidates near the manual placements. This is one room and one likely ceiling fixture with repeated views.

## Labels and data splits

1. Put each physical building in exactly one split before making any crops, transformations or composites. Keep every scan and alternate view of each fixture in that split. Keep building T and the basement as known diagnostic cases. Reserve other untouched buildings for the final blind comparison. [WILDS evaluation across environments](https://arxiv.org/abs/2012.07421)
2. Aim for a pilot with about 100 distinct vents and 100 distinct look-alike objects across at least five buildings. Include distant, occluded and slanted vents, duct undersides, drop ceilings, floor registers and different lighting. Include fully reviewed frames without visible vents. Prioritize varied fixtures and camera angles over near-duplicate frames.
3. The agents handle the labels. For each reviewed frame, draw the box around the visible vent face, record its physical fixture ID, and assign a shape and surface when supported by the picture. Keep uncertain objects or views marked for review and leave them out of the positive and negative totals until resolved. Review every visible target before marking a frame negative. Use saved manual placements and rejected suggestions as leads for the reviewer. Keep notes, attribution and source permission with each dataset batch. Give a second reviewer the ambiguous and high-impact examples and keep a small contact sheet for the owner's optional spot checks.
4. Use consented project images as the main source of training data. 3DFacilities has diffuser masks that can seed box labels after review and a research use agreement. Check the authors' terms before using it in a distributed model. Public reference photos should carry their original source and terms. [3DFacilities](https://zenodo.org/records/3549034) · [Terms of use](https://thomasczerniawski.com/wp-content/uploads/2018/01/3dfacilities-terms-of-use.pdf)

## Training comparisons

Use the same split, training budget and app processing for each data comparison. Keep a record of the images, transformations, configuration and exact checkpoint for each run.

| Run | Training inputs |
| --- | --- |
| Reference | The checkpoint bundled in the app. |
| A | Reviewed real iPad frames with mild camera-like light, noise, blur and scale changes. Transform their boxes with the images. |
| B | A plus hard negatives from training buildings, such as fabric labels, windows, outlets, smoke detectors, lights and equipment grilles. Review nearby objects before calling the frame negative. |
| C | B plus masked real vents pasted into plausible surfaces of other real training frames. Vary size, perspective and occlusion. Review the composite and every box. |
| D | B plus a small batch of layout-controlled generated examples for cases real scans rarely cover. Tag the origin and compare with the same labeling effort spent on more real frames. |

Real camera behavior and correct labels matter more than whether an example looks convincing at a glance. Include similar lighting, blur and texture in positives and negatives so the model has to learn the fixture. Use the same held-out data for each comparison. [Hard example mining](https://arxiv.org/abs/1604.03540) · [Copy-Paste](https://arxiv.org/abs/2012.07177) · [InstaGen](https://arxiv.org/abs/2402.05937) · [Apple ODGEN](https://machinelearning.apple.com/research/odgen)

## What to measure

- **Detector boxes.** Use confidence-ranked one-to-one matches between predictions and labels. Report AP50, AP50:95, small-vent recall, duplicate boxes, wrong classes and unreadable inputs. The current replay script reproduces the app's resize and inference, and its historical score allows multiple truths to credit the same detection. Keep the historical scores labeled and use the revised measure for model selection. [COCO evaluation](https://cocodataset.org/dataset/detection-eval.htm)
- **Live scan.** Count distinct fixtures found and false outlines per minute on the iPad. Record which candidates came from the trained model, the rectangle finder, or both. Compare stricter rectangle-only rules independently and count any real vents they suppress, especially lowered or duct-mounted vents. Record the step where each true vent was lost on its way to Possible Vents.
- **Finished room.** Count distinct true vents and wrong suggestions per room. Record marks waiting on alignment as placement outcomes. A user's mark should remain available for them to revisit.
- **Performance.** Record first load, median and 95th percentile frame-to-outline time while RoomPlan is running, dropped frames, memory and thermal behavior on both iPads. Build 92's detector averaged 15.8 ms on the test iPad with about 1.26 seconds of first-load time. Time the full pipeline as well. [Core ML performance reports](https://developer.apple.com/documentation/coreml/analyzing-a-core-ml-model-s-performance-in-xcode)

Compare unique vents found at the same false-outlines-per-minute rate. Inspect major failure cases and check that improvements hold across buildings. Task 80 took RF-DETR Nano at 384 pixels; for any later challenger, verify the exact permissive checkpoint, Core ML export and prediction parity before training, and compare the end-to-end timing on the iPad before choosing it. [RF-DETR checkpoints](https://rfdetr.roboflow.com/latest/learn/pretrained/) · [Core ML export](https://rfdetr.roboflow.com/latest/exports/coreml/)

Use BuildQueue for one baseline replay and one agreed comparison at a time. Reuse the same compiled build for screen checks that share it, and run the combined package and screen checks on the chosen release revision.
