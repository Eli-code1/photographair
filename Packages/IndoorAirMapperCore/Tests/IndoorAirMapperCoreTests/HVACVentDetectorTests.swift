import XCTest
import CoreGraphics
import simd
@testable import IndoorAirMapperCore

/// Task 59: the trained vent detector is a second source of candidates, behind a switch that is
/// off. Its boxes become candidates like rectangles, with the shape of their label and the source
/// "detector". Older files read as before.
final class HVACVentDetectorTests: XCTestCase {
    private func candidate() -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: 0, y: 2.5, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.3, heightMeters: 0.3,
            observationCount: 8, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 4, status: .stable
        )
    }

    private func observation(
        center: SIMD3<Float> = SIMD3(1, 2.7, -1), width: Float = 0.6, height: Float = 0.6, timestamp: TimeInterval = 0,
        source: HVACCandidateSource = .rectangle, shape: HVACCandidateShape = .rectangle
    ) -> HVACWorldObservation {
        var observation = HVACWorldObservation(
            center: center, normal: SIMD3(0, -1, 0), widthMeters: width, heightMeters: height, planeFitErrorMeters: 0.005,
            visionConfidence: 0.9, timestamp: timestamp, widthDirection: SIMD3(1, 0, 0)
        )
        observation.source = source
        observation.shape = shape
        return observation
    }

    // MARK: - The switch

    /// Task 60: the detector is on by default (the owner's decision). Build 57: the picture saving is on by
    /// default too (the owner: real scan pictures for the training set), until the research builds go wider.
    func testTheDetectorAndThePicturesAreOnAndOlderFlagsStillLoad() throws {
        XCTAssertTrue(FeatureFlags.defaults.ventDetector)
        XCTAssertTrue(FeatureFlags.defaults.datasetFrameCapture)
        let older = #"{"automaticHVACDetection":true,"qualitativeAirflow":true,"airflowStreamlines":true,"hvacTrainingDataCapture":false,"worldMapPersistence":false,"ventTypeSuggestion":true,"scanVentHighlights":true}"#
        let flags = try JSONDecoder().decode(FeatureFlags.self, from: Data(older.utf8))
        XCTAssertTrue(flags.ventDetector, "older flags without the key read it as on")
        XCTAssertTrue(flags.datasetFrameCapture, "older flags without the key read it as on")
        XCTAssertTrue(flags.scanVentHighlights)
        var on = FeatureFlags.defaults
        on.ventDetector = false
        XCTAssertEqual(try JSONDecoder().decode(FeatureFlags.self, from: JSONEncoder().encode(on)), on)
        on.ventDetector = true
        on.datasetFrameCapture = true
        XCTAssertEqual(try JSONDecoder().decode(FeatureFlags.self, from: JSONEncoder().encode(on)), on)
    }

    func testTheSwitchesAreNamedAsTheBriefSays() {
        XCTAssertEqual(HVACDetectorSettings.switchTitle, "Trained vent detector")
    }

    // MARK: - The shape and the source fields

    func testTheLabelsOfTheModelAreShapes() {
        XCTAssertEqual(HVACDetectorSettings.labels, ["square", "round", "slot", "floor", "wall", "fan"])
        XCTAssertEqual(HVACDetectorSettings.shape(forLabel: "square"), .square)
        XCTAssertEqual(HVACDetectorSettings.shape(forLabel: "round"), .round)
        XCTAssertEqual(HVACDetectorSettings.shape(forLabel: "slot"), .slot)
        XCTAssertEqual(HVACDetectorSettings.shape(forLabel: "floor"), .floor)
        XCTAssertEqual(HVACDetectorSettings.shape(forLabel: "wall"), .wall)
        XCTAssertEqual(HVACDetectorSettings.shape(forLabel: "fan"), .fan)
        XCTAssertNil(HVACDetectorSettings.shape(forLabel: "vent"), "a label the model does not have is not made up")
        XCTAssertEqual(HVACDetectorSettings.minimumConfidence, 0.4, "task 80: the new model's validation cutoff")
    }

    func testEveryShapeIsKeptInTheFileAndARectangleIsNotWritten() throws {
        for shape in HVACCandidateShape.allCases {
            var made = candidate()
            made.shape = shape
            let data = try JSONCoding.encoder().encode(made)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(object["shape"] as? String, shape == .rectangle ? nil : shape.rawValue)
            XCTAssertEqual(try JSONCoding.decoder().decode(HVACCandidate.self, from: data), made)
        }
        XCTAssertEqual(Set(HVACCandidateShape.allCases.map(\.rawValue)), ["rectangle", "round", "square", "slot", "floor", "wall", "fan"])
    }

    func testTheSourceAndTheDetectorSightingsAreKeptAndOlderFilesReadAsRectangle() throws {
        var seen = candidate()
        XCTAssertEqual(seen.source, .rectangle)
        XCTAssertEqual(seen.seenByDetector, 0)
        seen.source = .detector
        seen.seenByDetector = 5
        let data = try JSONCoding.encoder().encode(seen)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["source"] as? String, "detector")
        XCTAssertEqual(object["seenByDetector"] as? Int, 5)
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACCandidate.self, from: data), seen)

        object["source"] = nil
        object["seenByDetector"] = nil
        let older = try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(older.source, .rectangle)
        XCTAssertEqual(older.seenByDetector, 0)

        // A rectangle made now writes neither field, so a file of before reads equal to it.
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(candidate())) as? [String: Any])
        XCTAssertNil(plain["source"])
        XCTAssertNil(plain["seenByDetector"])
        let made = candidate()
        var turned = made
        turned.source = .detector
        turned.source = .rectangle
        turned.seenByDetector = 3
        turned.seenByDetector = 0
        XCTAssertEqual(turned, made)
    }

    /// The export says the words: the answers carry the shape and the source, and the README names them.
    func testTheAnswersAndTheExportSayTheShapeAndTheSource() throws {
        var seen = candidate()
        seen.shape = .slot
        seen.source = .detector
        seen.seenByDetector = 4
        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
        let facts = HVACAnswerEntryBuilder.facts(of: seen, surface: .ceiling, context: context)
        XCTAssertEqual(facts.shape, .slot)
        XCTAssertEqual(facts.source, .detector)
        XCTAssertEqual(facts.seenByDetector, 4)
        let plain = HVACAnswerEntryBuilder.facts(of: candidate(), surface: .ceiling, context: context)
        XCTAssertEqual(plain.source, .rectangle)
        XCTAssertEqual(plain.seenByDetector, 0)
        let older = try JSONCoding.decoder().decode(HVACAnswerFacts.self, from: Data(#"{"surfaceContext":"ceiling"}"#.utf8))
        XCTAssertNil(older.source)
        XCTAssertNil(older.seenByDetector)
        let readme = ExportReadme.text(projectName: "Test", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        for word in ["rectangle", "round", "square", "slot", "floor", "wall", "fan", "detector", "seenByDetector"] {
            XCTAssertTrue(readme.contains(word), word)
        }
    }

    // MARK: - A box of the detector as an image candidate

    func testABoxOfTheDetectorBecomesFourCornersFromTheTopLeft() throws {
        // Vision's box: origin at the bottom left, normalized.
        let box = CGRect(x: 0.2, y: 0.6, width: 0.3, height: 0.2)
        let made = try XCTUnwrap(ImageCornerConversion.candidate(visionBoundingBox: box, confidence: 0.8, shape: .round))
        XCTAssertEqual(made.topLeft.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(made.topLeft.y, 0.2, accuracy: 1e-9)
        XCTAssertEqual(made.topRight.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(made.bottomRight.y, 0.4, accuracy: 1e-9)
        XCTAssertEqual(made.bottomLeft.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(made.source, .detector)
        XCTAssertEqual(made.shape, .round)
        XCTAssertEqual(made.visionConfidence, 0.8)
        XCTAssertNil(ImageCornerConversion.candidate(visionBoundingBox: CGRect(x: 0.5, y: 0.5, width: 0.9, height: 0.2), confidence: 0.8, shape: .round))
        XCTAssertNil(ImageCornerConversion.candidate(visionBoundingBox: box, confidence: .nan, shape: .round))
        // A rectangle of the rectangle search says so.
        let rectangle = HVACImageCandidate(topLeft: .zero, topRight: .zero, bottomRight: .zero, bottomLeft: .zero, visionConfidence: 0.9)
        XCTAssertEqual(rectangle.source, .rectangle)
        XCTAssertEqual(rectangle.shape, .rectangle)
    }

    // MARK: - The tracker

    /// Task 36's rule joins a box of the detector with a rectangle of the same spot. The source
    /// keeps the first; the detector's sightings are counted next to the sightings.
    func testTheTrackerJoinsABoxOfTheDetectorWithARectangleOfTheSameSpot() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(timestamp: 0))
        tracker.ingest(observation(center: SIMD3(1.02, 2.7, -1), width: 0.7, height: 0.66, timestamp: 1, source: .detector, shape: .square))
        tracker.ingest(observation(timestamp: 2))
        tracker.ingest(observation(center: SIMD3(1.01, 2.7, -0.99), width: 0.68, height: 0.7, timestamp: 3, source: .detector, shape: .square))
        XCTAssertEqual(tracker.candidates.count, 1)
        let joined = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(joined.observationCount, 4)
        XCTAssertEqual(joined.source, .rectangle, "the first sighting was a rectangle")
        XCTAssertEqual(joined.seenByDetector, 2)
        XCTAssertEqual(joined.shape, .square, "the label of the detector")
    }

    func testACandidateFirstSeenByTheDetectorSaysSoAndTakesTheLabelSeenMostOften() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(timestamp: 0, source: .detector, shape: .round))
        tracker.ingest(observation(timestamp: 1, source: .detector, shape: .square))
        tracker.ingest(observation(timestamp: 2, source: .detector, shape: .square))
        tracker.ingest(observation(timestamp: 3))
        let seen = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(seen.source, .detector)
        XCTAssertEqual(seen.seenByDetector, 3)
        XCTAssertEqual(seen.shape, .square)

        var tie = HVACCandidateTracker()
        tie.ingest(observation(timestamp: 0, source: .detector, shape: .round))
        tie.ingest(observation(timestamp: 1, source: .detector, shape: .square))
        XCTAssertEqual(tie.candidates.first?.shape, .round, "a tie keeps the label seen first")

        var rectanglesOnly = HVACCandidateTracker()
        rectanglesOnly.ingest(observation(timestamp: 0))
        rectanglesOnly.ingest(observation(timestamp: 1))
        let plain = try XCTUnwrap(rectanglesOnly.candidates.first)
        XCTAssertEqual(plain.source, .rectangle)
        XCTAssertEqual(plain.seenByDetector, 0)
        XCTAssertEqual(plain.shape, .rectangle)
    }

    /// The drop by size applies to boxes of the detector too.
    func testTheDropBySizeAppliesToBoxesOfTheDetector() {
        XCTAssertTrue(HVACRectangleGate.isWindowOrDoorFrameBySize(observation(width: 1.6, height: 0.5, source: .detector, shape: .wall)))
        XCTAssertFalse(HVACRectangleGate.isWindowOrDoorFrameBySize(observation(width: 0.6, height: 0.6, source: .detector, shape: .square)))
    }

    // MARK: - The counts per source

    func testTheCountsPerSourceAndTheirLines() {
        var detector = HVACSourceStats()
        detector.addFrame(found: 3, droppedOnOpenings: 1, milliseconds: 20)
        detector.addFrame(found: 1, droppedOnOpenings: 0, milliseconds: 30)
        detector.droppedBySize += 1
        detector.ingested += 2
        XCTAssertEqual(detector.found, 4)
        XCTAssertEqual(detector.dropped, 2)
        XCTAssertEqual(detector.frames, 2)
        XCTAssertEqual(detector.meanMilliseconds ?? 0, 25, accuracy: 1e-9)
        XCTAssertEqual(detector.maximumMilliseconds, 30)
        XCTAssertEqual(
            detector.selfTestLine(.detector, modelLoadMilliseconds: 412.4),
            "hvac source=detector frames=2 found=4 dropped=2 droppedOnOpenings=1 droppedBySize=1 ingested=2 ms mean=25.0 max=30.0 modelLoadMs=412"
        )
        var rectangles = HVACSourceStats()
        rectangles.addFrame(found: 10, droppedOnOpenings: 2, milliseconds: 22)
        XCTAssertEqual(
            rectangles.selfTestLine(.rectangle, modelLoadMilliseconds: nil),
            "hvac source=rectangle frames=1 found=10 dropped=2 droppedOnOpenings=2 droppedBySize=0 ingested=0 ms mean=22.0 max=22.0"
        )
        XCTAssertEqual(
            HVACSourceStats().selfTestLine(.detector, modelLoadMilliseconds: nil),
            "hvac source=detector frames=0 found=0 dropped=0 droppedOnOpenings=0 droppedBySize=0 ingested=0 ms mean=none max=none modelLoadMs=none"
        )
        XCTAssertEqual(
            HVACSourceStats.scanLine(rectangles: rectangles, detector: detector, modelLoadMilliseconds: 412.4),
            "vent detector scan frames=2 found=4 dropped=2 ingested=2 ms mean=25.0 max=30.0 modelLoadMs=412; rectangles frames=1 found=10 dropped=2"
        )
        // Non finite times are not counted.
        var broken = HVACSourceStats()
        broken.addFrame(found: 0, droppedOnOpenings: 0, milliseconds: .nan)
        XCTAssertEqual(broken.frames, 1)
        XCTAssertNil(broken.meanMilliseconds)
    }
}
