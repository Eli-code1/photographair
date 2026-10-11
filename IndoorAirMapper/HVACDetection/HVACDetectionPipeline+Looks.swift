import Foundation
import IndoorAirMapperCore

/// Task 41: the look of the candidates' pictures (`HVACPictureLookAnalyzer`), made off the main
/// thread once per picture and kept with the picture's info.
extension HVACDetectionPipeline {
    /// The look of each picture that has none yet. Vision runs in one detached task for all of them.
    func makeLooks(for pictures: [(candidateID: UUID, quality: Float, jpeg: Data)]) async {
        let missing = pictures.filter { looks[$0.candidateID]?.quality != $0.quality && failedLooks[$0.candidateID] != $0.quality }
        guard !missing.isEmpty else { return }
        AppLog.step("look of candidates")
        let results = await Task.detached(priority: .utility) {
            missing.map { (candidateID: $0.candidateID, quality: $0.quality, result: HVACPictureLookAnalyzer.analyze(jpeg: $0.jpeg)) }
        }.value
        for item in results {
            guard let result = item.result else {
                failedLooks[item.candidateID] = item.quality
                continue
            }
            looks[item.candidateID] = (item.quality, result.look)
            recordLookTime(classify: result.classifyMilliseconds, featurePrint: result.featurePrintMilliseconds, ventLook: result.ventLookMilliseconds)
        }
    }

    /// `info` with the look made for its picture, for each part it has none of. Task 52: a picture
    /// of an older file has Vision's labels but no look of MobileCLIP; it gets that one here.
    func withLook(_ info: HVACCandidateThumbnailInfo) -> HVACCandidateThumbnailInfo {
        guard let cached = looks[info.candidateID], cached.quality == info.visionConfidence else { return info }
        var copy = info
        if info.visionLabels == nil {
            copy.visionLabels = cached.look.labels
            copy.featurePrint = cached.look.featurePrint
        }
        // A look of other prompts, or of a file without a revision, is replaced by the new one.
        if info.needsVentLook(currentRevision: MobileCLIPImageModel.prompts?.revision), let look = cached.look.ventLook {
            copy.ventLook = look
            copy.ventLookRevision = cached.look.ventLookRevision
        }
        return copy
    }

    /// A picture whose look is not complete: no labels (before task 41), or no look of MobileCLIP
    /// made with the prompts the app carries (before task 52, or other prompts). Each is made once
    /// per picture and session, also when the model is missing.
    static func lacksLook(_ info: HVACCandidateThumbnailInfo) -> Bool {
        info.visionLabels == nil || info.needsVentLook(currentRevision: MobileCLIPImageModel.prompts?.revision)
    }
}
