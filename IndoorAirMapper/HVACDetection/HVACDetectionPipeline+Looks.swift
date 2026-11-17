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
            recordLookTime(classify: result.classifyMilliseconds, featurePrint: result.featurePrintMilliseconds)
        }
    }

    /// `info` with the labels and print made for its picture, when it has none (a picture of a file
    /// before task 41). Task b104: a `ventLook` an older file carries is kept as it is, and no new
    /// one is made.
    func withLook(_ info: HVACCandidateThumbnailInfo) -> HVACCandidateThumbnailInfo {
        guard info.visionLabels == nil, let cached = looks[info.candidateID], cached.quality == info.visionConfidence else { return info }
        var copy = info
        copy.visionLabels = cached.look.labels
        copy.featurePrint = cached.look.featurePrint
        return copy
    }

    /// A picture without Vision's labels (before task 41). Each is made once per picture and session.
    static func lacksLook(_ info: HVACCandidateThumbnailInfo) -> Bool {
        info.visionLabels == nil
    }
}
