#if DEBUG
import Foundation
import IndoorAirMapperCore

/// One run of the placement advisor on a saved room, with its timing, for the diagnostics screen and the device
/// self test. Shared so both show exactly the same thing.
struct PlacementTestRun: Sendable {
    var result: SamplerPlacementResult
    var elapsedSeconds: Double
    /// The written guidance's suggestion for the same room and sampler type, for comparison.
    var guidance: PlacementGuidanceResult
    /// The same, computed as if no tripod were at hand.
    var guidanceWithoutTripod: PlacementGuidanceResult

    /// The two sampler types the lab uses, from the one dimensions table.
    static let samplerTypes = SamplerDimensions.all.map(\.samplerType)

    enum LoadError: Error {
        case roomNotReadable
    }

    @MainActor
    static func run(
        store: any ProjectStoring,
        projectID: UUID,
        roomID: UUID,
        samplerType: String,
        reasoner: (any PlacementReasoner)?
    ) async throws -> PlacementTestRun {
        let geometry: RoomGeometry?
        let annotations: RoomAnnotations
        do {
            // Task 133: as Review in 3D reads it, in the scan's frame where the annotations are.
            let stored = try await store.loadGeometryInTheScanFrame(projectID: projectID, roomID: roomID)
            annotations = try await store.loadAnnotationsInTheScanFrame(projectID: projectID, roomID: roomID)
            // Task 30: the current door and window states, as the review's suggestion uses them.
            geometry = await RoomOpeningsLoader.load(store: store, projectID: projectID, roomID: roomID, geometry: stored, annotations: annotations).currentGeometry(stored)
        } catch {
            throw LoadError.roomNotReadable
        }
        let start = ContinuousClock.now
        let result = await SamplerPlacementAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: annotations,
            samplerKind: samplerType, reasoner: reasoner, now: Date()
        )
        let elapsed = start.duration(to: .now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let guidance = PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerType, now: Date()
        )
        let withoutTripod = PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerType, standAvailable: false, now: Date()
        )
        return PlacementTestRun(result: result, elapsedSeconds: seconds, guidance: guidance, guidanceWithoutTripod: withoutTripod)
    }

    var secondsText: String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), elapsedSeconds)
    }

    /// The chosen ids and reasons, used to compare repeated runs.
    var answerSignature: String {
        let choices = result.suggestions.map { "\($0.candidateID): \($0.reason ?? "no usable reason")" }.joined(separator: " | ")
        return "\(result.status.rawValue) [\(choices)] \(result.summary)"
    }

    var rawAnswerText: String {
        guard let raw = result.rawAnswer else { return "None" }
        let choices = raw.choices.map { "\($0.candidateID): \($0.reason)" }.joined(separator: "\n")
        return choices + (choices.isEmpty ? "" : "\n") + "Overall: \(raw.overall)"
    }
}
#endif
