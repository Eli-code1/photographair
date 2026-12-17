import CoreGraphics
import CoreML
import Foundation
import ImageIO
import os
import IndoorAirMapperCore

/// Task 84: the people check of Check Pictures (`PicturePersonRule`). RF-DETR Nano with its standard COCO weights
/// (Roboflow, Apache 2.0), converted with Roboflow's own Core ML exporter (half precision) and compiled ahead
/// (`Resources/PersonDetectorRFDETR.mlmodelc`). It replaces Apple's five people requests (`SyncVisionPeopleCheck`,
/// kept for reference), whose person outline held back 54 of the owner's room pictures with no one in them.
///
/// Nothing leaves the iPad. When the model can't load or a picture can't be read, it throws, and the picture stays,
/// as before: a picture held back by mistake costs one tap, one sent by mistake costs someone's privacy.
struct SyncRFDETRPeopleCheck: SyncPeopleChecking {
    var priority: TaskPriority = .utility
    /// Review must-fix 1: Review Pictures' own check waits for the model, never taking the look ahead's shortcut after
    /// the longest wait; the screen's 5 seconds free the grid.
    var forReviewPictures = false

    func showsPeople(imageAt url: URL) async throws -> Bool {
        let loaded = try await PersonDetectorModel.shared.waitUntilLoaded(forReviewPictures: forReviewPictures)
        return try await Task.detached(priority: priority) {
            try Self.look(at: url, with: loaded)
        }.value
    }

    /// The longest side the picture is decoded at. A smooth decode at this size, then the model's own shrink to its
    /// square: close to how the model was trained (smoothed shrinks), and a 12 MP picture never sits whole in memory.
    static let decodeLongestSide = 1024

    private static func look(at url: URL, with loaded: PersonDetectorModel.Loaded) throws -> Bool {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceThumbnailMaxPixelSize: decodeLongestSide,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let pixels = CGImageRGBSource(image) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let side = RFDETRVentModel.inputSide
        var confidences: [Float] = []
        for turns in PicturePersonRule.quarterTurns {
            let input = try MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float32)
            RFDETRVentModel.fillInput(
                UnsafeMutableBufferPointer(start: input.dataPointer.assumingMemoryBound(to: Float.self), count: input.count),
                side: side, source: pixels, quarterTurns: turns, normalize: true
            )
            let output = try loaded.model.prediction(from: MLDictionaryFeatureProvider(dictionary: [loaded.input: MLFeatureValue(multiArray: input)]))
            guard let logits = output.featureValue(for: loaded.scores)?.multiArrayValue,
                  let confidence = PicturePersonRule.bestPersonConfidence(personLogits: personLogits(of: logits)) else {
                // An answer that can't be trusted is no answer: the picture stays (review of 2026-11-24).
                throw CocoaError(.fileReadUnknown)
            }
            confidences.append(confidence)
            // One look with a person is enough.
            if PicturePersonRule.showsPeople(bestConfidences: confidences) { return true }
        }
        return false
    }

    /// The person logit of every query, read through the array's own strides (safe when the model's output is laid
    /// out with gaps). Empty when the shape isn't queries by classes with the person class in it.
    static func personLogits(of logits: MLMultiArray) -> [Float] {
        let shape = logits.shape.map(\.intValue)
        guard shape.count == 3, shape[0] == 1, shape[2] > PicturePersonRule.personClass else { return [] }
        let personClass = NSNumber(value: PicturePersonRule.personClass)
        return (0..<shape[1]).map { query in logits[[0, NSNumber(value: query), personClass]].floatValue }
    }
}

/// Task 84: the person model, loaded once in the background from launch (`BackgroundLoad`), so nothing on the main
/// thread ever waits for it. The checks run off the main thread and wait for the load there.
final class PersonDetectorModel: @unchecked Sendable {
    static let shared = PersonDetectorModel()
    static let resourceName = "PersonDetectorRFDETR"
    /// The longest a check waits for the first load (the first load after an install can take tens of seconds).
    static let longestWaitSeconds: TimeInterval = PicturePrecheckRule.longestModelWaitSeconds

    struct Loaded: @unchecked Sendable {
        let model: MLModel
        let input: String
        let scores: String
    }

    private struct Unavailable: Error, CustomStringConvertible { let description: String }

    private let loader = BackgroundLoad<Loaded>(
        load: { try PersonDetectorModel.loadFromBundle() },
        onFinish: { result, milliseconds in
            switch result {
            case .success:
                AppLog.record("sync", "people check model loaded ms=\(Int(milliseconds.rounded())) inBackground=true units=gpu")
                // Review must-fix 1: a long wait before is over.
                PersonDetectorModel.waitedTooLong.withLock { $0 = false }
            case .failure(let error):
                AppLog.record("sync", "people check model unavailable: \(String(describing: error).prefix(160))")
            }
            // Task 88: the places that open Review Pictures look again (`PicturePrecheck.peopleModelSettled`).
            Task { @MainActor in PersonDetectorModel.whenSettled?() }
        }
    )

    /// Task 88: called on the main thread once the load has finished or failed. Review minor 3: and when a load is tried
    /// again, so the places count again.
    @MainActor static var whenSettled: (() -> Void)?

    func prepare() { loader.start() }

    /// Task 102: told when a camera screen opens and closes (`RootView`). A load waits here before it reads the model file
    /// and before its practice prediction while one shows: on the owner's iPad (build 97) the load started at launch and its
    /// practice ran during the scan. A model file already being read when a scan starts is read to the end beside it.
    static let cameraGate = CameraOffGate()

    /// Task 102: a failed load is tried again when the camera stops, when a pass starts and when someone opens Review
    /// Pictures (`PicturePrecheckRule.triesThePeopleModelAgain`), three loads by themselves, never with a camera screen
    /// showing.
    /// Review should-fix 3: opening Review Pictures always gets its own try (`.reviewPicturesOpened` has no count), and
    /// the places say "couldn't check" for the model only after that try failed (`triedFromReviewPictures`).
    func tryAgain(at moment: PicturePrecheckRule.PeopleModelMoment, cameraRuns: Bool) {
        let fromReviewPictures = moment == .reviewPicturesOpened
        let started = PicturePrecheckRule.triesThePeopleModelAgain(at: moment, failed: loader.isFailed, attempts: loader.attempts, cameraRuns: cameraRuns)
            && loader.tryAgain(upTo: fromReviewPictures ? Int.max : PicturePrecheckRule.peopleModelLoadAttempts)
        // Review Pictures opened while the model loads: that load is its try. Second review minor 1: a load the iPad
        // starts by itself is a new round, so an older Review Pictures try no longer counts.
        let loaded = loader.value != nil, failed = loader.isFailed
        triedFromReviewPictures.withLock {
            $0 = PicturePrecheckRule.reviewPicturesTried(at: moment, before: $0, startedALoad: started, loaded: loaded, failed: failed)
        }
        guard started else { return }
        Self.waitedTooLong.withLock { $0 = false }
        AppLog.record("sync", "people check model load tried again (\(moment.rawValue)) attempt=\(loader.attempts)")
        // Review minor 3: the places count again, so a card that showed nothing says "Checking" now.
        Task { @MainActor in PersonDetectorModel.whenSettled?() }
    }

    /// Review should-fix 3: Review Pictures opened and the model wasn't there, so its try was made.
    private let triedFromReviewPictures = OSAllocatedUnfairLock(initialState: false)
    /// Review should-fix 3: when the app last left the front. Second review minor 2: and how long it was away in all, so
    /// the wait for the model leaves that time out.
    private let awayTime = OSAllocatedUnfairLock(initialState: AwayTime())

    func leftTheFront() {
        awayTime.withLock { $0.left(at: Date()) }
    }

    /// Second review minor 2: every second the app was in the background so far.
    private func awaySeconds(at now: Date) -> Double {
        awayTime.withLock { $0.seconds(at: now) }
    }

    /// Review should-fix 3: back at the front after `PicturePrecheckRule.freshLoadsAfterSecondsAway` or more, a failed
    /// model gets a fresh round of loads (the pass this coming back starts tries the first).
    func cameBackToTheFront() {
        let away = awayTime.withLock { $0.cameBack(at: Date()) }
        guard PicturePrecheckRule.startsAFreshRoundOfLoads(secondsAway: away), loader.resetAttempts() else { return }
        triedFromReviewPictures.withLock { $0 = false }
        AppLog.record("sync", "people check model gets a fresh round of loads after \(Int(away ?? 0)) s away")
    }

    /// Task 102: the model is loaded.
    var isLoaded: Bool { loader.value != nil }

    /// Task 102: a load runs now.
    var isLoading: Bool { loader.isLoading }

    /// Review minor 2: the last load failed (it may be tried again).
    var hasFailed: Bool { loader.isFailed }

    /// Task 102: the iPad gave up on the model: Review Pictures' own try failed too (review should-fix 3).
    var gaveUp: Bool {
        PicturePrecheckRule.peopleModelGaveUp(loaded: loader.value != nil, failed: loader.isFailed,
                                              triedFromReviewPictures: triedFromReviewPictures.withLock { $0 })
    }

    /// Review A: a pass waited `PicturePrecheckRule.longestModelWaitSeconds` and the model still hadn't loaded, so the
    /// checks answer at once that the model isn't ready (task 102: never "couldn't check"; the pictures wait for the
    /// next pass, which starts when the model is there). Cleared when a load is tried again.
    /// Review must-fix 1: also cleared when the load works and when the camera stops (`cameraStopped`).
    /// Static, so the load's finish (in `loader`'s own initializer) can clear it; there is one model.
    fileprivate static let waitedTooLong = OSAllocatedUnfairLock(initialState: false)

    /// Review must-fix 1: a camera screen closed, so the look ahead's checks wait for the model again.
    func cameraStopped() {
        Self.waitedTooLong.withLock { $0 = false }
    }

    /// Task 88: waits, off the main thread and however long the first load takes, until the model is loaded or failed.
    /// The look ahead waits here before its first picture, so a slow first load after an install never makes a
    /// picture count as one no check could read.
    /// It doesn't start the load itself: that starts at launch or when the camera stops (`startsThePeopleModelLoad`),
    /// so a pass never loads the model while a camera screen runs.
    ///
    /// Review A: at most `PicturePrecheckRule.longestModelWaitSeconds`, the same as a check waits. After it the checks
    /// answer at once that the model isn't ready (`PeopleCheckNotReady`). Task 102: the pictures are still being checked,
    /// never "couldn't check"; the places say so, and the next pass looks once the model is there.
    /// Review must-fix 1: the time a camera screen shows doesn't count (`ModelWaitClock`): the load holds then. Second
    /// review minors 2 and 3: nor the time in the background, and a load tried again gets its own wait.
    func waitUntilSettled() async {
        var clock = newWaitClock()
        while loader.value == nil, !loader.isFailed, !Task.isCancelled {
            tick(&clock)
            if clock.isPastTheLongestWait {
                Self.waitedTooLong.withLock { $0 = true }
                AppLog.record("sync", "people check model still loading after \(Int(PicturePrecheckRule.longestModelWaitSeconds)) s: the pictures wait for their check until it loads")
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// The loaded model, waiting off the main thread for the background load. Task 102: throws `PeopleCheckNotReady` when
    /// the model isn't there (failed, or still loading after the longest wait), so the picture is not counted as one no
    /// check could read: it keeps no answer and is looked at again.
    func waitUntilLoaded(forReviewPictures: Bool = false) async throws -> Loaded {
        loader.start()
        var clock = newWaitClock()
        while true {
            if let loaded = loader.value { return loaded }
            if loader.isFailed { throw PeopleCheckNotReady() }
            // Review A: a pass already waited the longest wait: the look ahead answers at once that the check can't run.
            // Review must-fix 1: never Review Pictures' own check.
            if PicturePrecheckRule.answersAtOnceThatTheModelIsMissing(waitedTooLong: Self.waitedTooLong.withLock({ $0 }), forReviewPictures: forReviewPictures) {
                throw PeopleCheckNotReady()
            }
            tick(&clock)
            if clock.isPastTheLongestWait { throw PeopleCheckNotReady() }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Second review minors 2 and 3: a wait starts now, for the load started last.
    private func newWaitClock() -> ModelWaitClock {
        let now = Date()
        return ModelWaitClock(start: now, awaySeconds: awaySeconds(at: now), attempt: loader.attempts)
    }

    private func tick(_ clock: inout ModelWaitClock) {
        let now = Date()
        clock.tick(now: now, cameraRuns: Self.cameraGate.cameraRuns, awaySeconds: awaySeconds(at: now), attempt: loader.attempts)
    }

    /// Task 88: the graphics chip, not the Neural Engine. Measured on the Mac (buildq 8yeov72af, fresh copies of the
    /// model each time): the first load with the Neural Engine took 46 to 51 seconds alone and 110 to 127 seconds while
    /// the vent model loaded too (the iPad after an install: 90 seconds); on the graphics chip 1 to 8 seconds, while the
    /// vent model beside it took 55 and 76 seconds (45 and 57 beside the people model on the Neural Engine, 45 alone). A prediction takes 27 to 34 ms against 17, so a
    /// picture's four looks cost about a tenth of a second more. Loading one after the other gained nothing: the people
    /// model was ready after 98 seconds behind the vent model. On the 4,768 public test photos of task 84 (buildq 8yewoxes8) the app's
    /// own check gave the same answer on 4,763: 980 of the 1,000 people photos caught (981 on the Neural Engine), 81 of
    /// 2,294 home pictures held (82); the five that changed scored within 0.02 of the 0.5 cutoff, two each way.
    static let computeUnits: MLComputeUnits = .cpuAndGPU

    private static var configuration: MLModelConfiguration {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        return configuration
    }

    private static func loadFromBundle() throws -> Loaded {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "mlmodelc") else {
            throw Unavailable(description: "not in the app")
        }
        waitForTheCamera(before: "the load")
        let model = try MLModel(contentsOf: url, configuration: configuration)
        let description = model.modelDescription
        guard let input = description.inputDescriptionsByName.keys.first,
              let scores = description.outputDescriptionsByName.first(where: { ($0.value.multiArrayConstraint?.shape.last?.intValue ?? 0) > 4 })?.key else {
            throw Unavailable(description: "unexpected inputs or outputs")
        }
        // One practice prediction here, so the slow first one never lands in a check (task 81). Task 102: on a plain mid
        // grey picture. Core ML leaves a new MLMultiArray's memory as it was ("The contents of the object are left
        // uninitialized; the client must initialize it."), and on the owner's iPad (build 97) the practice on that leftover
        // memory gave no usable answer, so the model counted as failed for the whole launch.
        let practice = try RFDETRPracticeInput.make()
        waitForTheCamera(before: "the practice prediction")
        let answer = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [input: MLFeatureValue(multiArray: practice)]))
        // A model whose practice answer isn't usable must not judge pictures (review of 2026-11-24).
        guard let logits = answer.featureValue(for: scores)?.multiArrayValue else {
            throw Unavailable(description: "the practice prediction gave no person scores")
        }
        if let reason = PicturePersonRule.unusableAnswer(personLogits: SyncRFDETRPeopleCheck.personLogits(of: logits)) {
            throw Unavailable(description: "the practice prediction gave no usable answer: \(reason)")
        }
        return Loaded(model: model, input: input, scores: scores)
    }

    /// Task 102: holds this background load while a camera screen shows.
    private static func waitForTheCamera(before step: String) {
        guard cameraGate.cameraRuns else { return }
        AppLog.record("sync", "people check model waits for the camera to stop before \(step)")
        cameraGate.waitUntilTheCameraIsOff()
    }
}

/// A picture file's pixels as red, green and blue from 0 to 1, for `RFDETRVentModel.fillInput`.
struct CGImageRGBSource: RFDETRPixelSource {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: CGImage) {
        let w = image.width, h = image.height
        width = w
        height = h
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        bytes = buffer
    }

    func rgb(x: Int, y: Int) -> SIMD3<Float> {
        let index = (y * width + x) * 4
        return SIMD3(Float(bytes[index]), Float(bytes[index + 1]), Float(bytes[index + 2])) / 255
    }
}
