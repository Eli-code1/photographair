// Runs the vent detector of Indoor Air Mapper on pictures through Vision, as the app does
// (task 59, docs/VENT-DETECTOR.md): VNCoreMLRequest, crop and scale "scale fill", the picture at
// its own size and orientation, non maximum suppression at IoU 0.45. A Mac program; it is not part
// of the app. No picture or box is in the repository.
//
//     swiftc -O -o /tmp/detect-vents Scripts/VentDetector/detect.swift
//     /tmp/detect-vents <model.mlmodel> <pictures folder> <out.json> [annotations.json] [confidence]
//
// <pictures folder>: every .jpg, .jpeg, and .png in it, for example the dataset-frames/ folder of a
// room pulled from the iPad. <out.json>: every box with its label and confidence, in pixels from
// the top left, and the milliseconds per picture. The confidence (default 0.5, the app's) is the
// lowest box kept.
//
// With [annotations.json] (Create ML's format, see train.swift; "image" is the file name in the
// folder) it also scores: a vent is found when a box of any label has IoU 0.5 or more with it, with
// the right label counted apart; a box is false when its IoU is under 0.3 with every vent.
import CoreML
import Foundation
import ImageIO
import Vision

struct Box: Codable {
    var label: String
    var confidence: Double
    /// x, y of the top left corner, width, height, in pixels.
    var pixels: [Double]
}

struct PictureResult: Codable {
    var width: Int
    var height: Int
    var milliseconds: Double
    var boxes: [Box]
}

struct Annotation: Decodable {
    struct Entry: Decodable {
        struct Coordinates: Decodable { var x, y, width, height: Double }
        var label: String
        var coordinates: Coordinates
    }
    var image: String
    var annotations: [Entry]
}

/// The two optional inputs of the model's non maximum suppression.
final class Thresholds: NSObject, MLFeatureProvider {
    let confidence: Double
    init(confidence: Double) { self.confidence = confidence }
    var featureNames: Set<String> { ["confidenceThreshold", "iouThreshold"] }
    func featureValue(for name: String) -> MLFeatureValue? {
        switch name {
        case "confidenceThreshold": return MLFeatureValue(double: confidence)
        case "iouThreshold": return MLFeatureValue(double: 0.45)
        default: return nil
        }
    }
}

func iou(_ a: [Double], _ b: [Double]) -> Double {
    let left = max(a[0], b[0]), top = max(a[1], b[1])
    let right = min(a[0] + a[2], b[0] + b[2]), bottom = min(a[1] + a[3], b[1] + b[3])
    let inter = max(0, right - left) * max(0, bottom - top)
    let union = a[2] * a[3] + b[2] * b[3] - inter
    return union > 0 ? inter / union : 0
}

let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
    print("usage: detect-vents <model.mlmodel> <pictures folder> <out.json> [annotations.json] [confidence]")
    exit(2)
}
let confidence = arguments.count > 5 ? Double(arguments[5]) ?? 0.5 : 0.5
let compiled = try MLModel.compileModel(at: URL(fileURLWithPath: arguments[1]))
let model = try VNCoreMLModel(for: MLModel(contentsOf: compiled, configuration: MLModelConfiguration()))
model.featureProvider = Thresholds(confidence: confidence)

let folder = URL(fileURLWithPath: arguments[2], isDirectory: true)
let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    .filter { ["jpg", "jpeg", "png"].contains(($0 as NSString).pathExtension.lowercased()) }
    .sorted()
var results: [String: PictureResult] = [:]
for name in names {
    let url = folder.appendingPathComponent(name)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        print("cannot read", name)
        continue
    }
    let width = Double(image.width), height = Double(image.height)
    let request = VNCoreMLRequest(model: model)
    request.imageCropAndScaleOption = .scaleFill
    let started = Date()
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    let milliseconds = Date().timeIntervalSince(started) * 1000
    let boxes = (request.results as? [VNRecognizedObjectObservation] ?? []).compactMap { observation -> Box? in
        guard Double(observation.confidence) >= confidence, let label = observation.labels.first?.identifier else { return nil }
        let box = observation.boundingBox
        return Box(
            label: label, confidence: Double(observation.confidence),
            pixels: [box.minX * width, (1 - box.maxY) * height, box.width * width, box.height * height]
        )
    }
    results[name] = PictureResult(width: image.width, height: image.height, milliseconds: milliseconds, boxes: boxes)
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(results).write(to: URL(fileURLWithPath: arguments[3]))
let times = results.values.map(\.milliseconds).sorted()
print(String(format: "pictures %d, ms median %.1f", times.count, times.isEmpty ? 0 : times[times.count / 2]))

if arguments.count > 4 {
    let annotations = try JSONDecoder().decode([Annotation].self, from: Data(contentsOf: URL(fileURLWithPath: arguments[4])))
    var vents = 0, found = 0, foundWithLabel = 0, falseBoxes = 0, pictures = 0
    for picture in annotations {
        guard let result = results[(picture.image as NSString).lastPathComponent] else { continue }
        pictures += 1
        let truth = picture.annotations.map { entry -> (String, [Double]) in
            let c = entry.coordinates
            return (entry.label, [c.x - c.width / 2, c.y - c.height / 2, c.width, c.height])
        }
        vents += truth.count
        for (label, box) in truth {
            let hits = result.boxes.filter { iou($0.pixels, box) >= 0.5 }
            if !hits.isEmpty { found += 1 }
            if hits.contains(where: { $0.label == label }) { foundWithLabel += 1 }
        }
        falseBoxes += result.boxes.filter { box in truth.allSatisfy { iou(box.pixels, $0.1) < 0.3 } }.count
    }
    print("scored pictures \(pictures), vents \(vents), found at IoU 0.5 \(found) (right label \(foundWithLabel)), "
        + String(format: "false boxes %d (%.2f per picture)", falseBoxes, pictures > 0 ? Double(falseBoxes) / Double(pictures) : 0))
}
