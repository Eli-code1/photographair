// Trains the vent detector of Indoor Air Mapper (task 59, docs/VENT-DETECTOR.md): a Create ML
// object detector, transfer learning on Vision's object print, as the shipped model was made.
// A Mac program; it is not part of the app. No picture or box is in the repository.
//
// Build and run outside the repository's app folder, for example:
//
//     swiftc -O -o /tmp/train-vent-detector Scripts/VentDetector/train.swift
//     /tmp/train-vent-detector <images folder> <annotations.json> <iterations> <out.mlmodel>
//
// <annotations.json> is Create ML's format: an array with one entry per picture,
//     {"image": "<path relative to the images folder>",
//      "annotations": [{"label": "round", "coordinates": {"x": 512, "y": 300, "width": 120, "height": 90}}]}
// in pixels, x and y the center of the box, origin at the top left. Labels: square, round, slot,
// floor, wall, fan (HVACDetectorSettings.labels). A picture with no vent keeps an empty list.
//
// The shipped model: 101 pictures of the owner's synthetic set (split r1 of spike-createml-report.md),
// 500 iterations, about 14 minutes on an M1. More iterations were no better on held-out pictures.
import CoreML
import CreateML
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 5, let iterations = Int(arguments[3]), iterations > 0 else {
    print("usage: train-vent-detector <images folder> <annotations.json> <iterations> <out.mlmodel>")
    exit(2)
}
let images = URL(fileURLWithPath: arguments[1], isDirectory: true)
let annotations = URL(fileURLWithPath: arguments[2])
let output = URL(fileURLWithPath: arguments[4])

// No validation split: the held-out pictures are measured afterwards with detect.swift.
let parameters = MLObjectDetector.ModelParameters(
    validation: .none, batchSize: nil, maxIterations: iterations,
    algorithm: .transferLearning(.objectPrint(revision: 1))
)
let started = Date()
do {
    let detector = try MLObjectDetector(
        trainingData: .directoryWithImages(at: images, annotationFile: annotations),
        parameters: parameters,
        annotationType: .boundingBox(units: .pixel, origin: .topLeft, anchor: .center)
    )
    print(String(format: "training seconds: %.0f", Date().timeIntervalSince(started)))
    print("training metrics:", detector.trainingMetrics)
    let metadata = MLModelMetadata(
        author: "Indoor Air Mapper", shortDescription: "Vent detector, six classes, trained on the owner's own pictures",
        version: "\(iterations) iterations"
    )
    try detector.write(to: output, metadata: metadata)
    print("wrote", output.path)
} catch {
    print("error:", error)
    exit(1)
}
