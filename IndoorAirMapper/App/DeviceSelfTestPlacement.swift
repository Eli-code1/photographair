#if DEBUG
// Debug builds only. The `placement` mode of DeviceSelfTest: shows what the on-device model answers for the rooms
// saved on this iPad. Nothing is scanned or changed. For every saved room of every project and both sampler types,
// the advisor runs twice (to see whether the answer is stable) and prints one line per result.
//
// Privacy: room names are printed as their length only. The facts contain no user notes or user-entered IDs.
// The model's reasons are about the room's geometry and are printed as they came.

import Foundation
import IndoorAirMapperCore

extension DeviceSelfTest {
    func runPlacement() async throws {
        let reasoner = environment.placementReasoner
        placementLine("model availability=\"\(AppleIntelligencePlacementReasoner.currentAvailability().description)\" reasoner=\(reasoner == nil ? "none" : "onDevice")")
        placementLine("model options=\"\(PlacementModelSettings.description)\"")
        let projects = try await store.listProjects()
        var roomCount = 0
        for (projectIndex, summary) in projects.enumerated() {
            let rooms = try await store.roomSummaries(projectID: summary.project.id)
            for (roomIndex, room) in rooms.enumerated() {
                roomCount += 1
                let label = "p\(projectIndex + 1)r\(roomIndex + 1)"
                for samplerType in PlacementTestRun.samplerTypes {
                    try await reportPlacement(label: label, nameLength: room.room.name.count, projectID: summary.project.id, roomID: room.room.id, samplerType: samplerType, reasoner: reasoner)
                }
            }
        }
        placementLine("rooms=\(roomCount)")
    }

    private func reportPlacement(label: String, nameLength: Int, projectID: UUID, roomID: UUID, samplerType: String, reasoner: (any PlacementReasoner)?) async throws {
        let first: PlacementTestRun
        let second: PlacementTestRun
        do {
            first = try await PlacementTestRun.run(store: store, projectID: projectID, roomID: roomID, samplerType: samplerType, reasoner: reasoner)
            second = try await PlacementTestRun.run(store: store, projectID: projectID, roomID: roomID, samplerType: samplerType, reasoner: reasoner)
        } catch {
            placementLine("\(label) sampler=\(samplerType) roomNotReadable")
            return
        }
        let result = first.result
        let prefix = "\(label) nameLength=\(nameLength) sampler=\(samplerType)"
        placementLine("\(prefix) candidates=\(result.facts.candidates.count) tried=\(result.candidateCountsTried.map(String.init).joined(separator: ",")) "
            + "status=\(result.status.rawValue) seconds=\(first.secondsText)"
            + (result.failureReason.map { " failure=\"\($0)\"" } ?? ""))
        for suggestion in result.suggestions {
            placementLine("\(prefix) choice \(suggestion.rankLabel) \(suggestion.candidateID) surface=\"\(suggestion.surface)\" "
                + "height=\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), suggestion.surfaceHeightAboveFloorMeters)) reason=\"\(SelfTestText.oneLine(suggestion.reason ?? suggestion.reasonNote ?? ""))\"")
        }
        placementLine("\(prefix) overall=\"\(SelfTestText.oneLine(result.summary))\"")
        if let raw = result.rawAnswer {
            let choices = raw.choices.map { "\($0.candidateID): \($0.reason)" }.joined(separator: " | ")
            placementLine("\(prefix) raw=\"\(SelfTestText.oneLine(choices))\" rawOverall=\"\(SelfTestText.oneLine(raw.overall))\"")
        }
        for removal in result.removed {
            placementLine("\(prefix) removed \"\(SelfTestText.oneLine(removal))\"")
        }
        for guidance in [first.guidance, first.guidanceWithoutTripod] {
            let mode = guidance.standAvailable ? "tripod" : "noTripod"
            placementLine("\(prefix) guidance \(mode) \(guidance.guidanceName) v\(guidance.guidanceVersion) summary=\"\(SelfTestText.oneLine(guidance.summary))\" "
                + "relaxed=\(guidance.relaxedPrinciples.map { String($0.rawValue) }.joined(separator: ","))")
            for suggestion in guidance.suggestions {
                placementLine("\(prefix) guidance \(mode) \(suggestion.label)\(suggestion.note.map { " (\($0))" } ?? "") surface=\"\(suggestion.surface)\" "
                    + "intake=\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), suggestion.intakeHeightAboveFloorMeters)) "
                    + "weak=\(suggestion.weaknesses.map { String($0.rawValue) }.joined(separator: ",")) sentence=\"\(SelfTestText.oneLine(suggestion.sentence))\"")
            }
        }
        for missing in first.guidance.notKnown {
            placementLine("\(prefix) guidance notKnown \"\(SelfTestText.oneLine(missing))\"")
        }
        placementLine("\(prefix) secondRun status=\(second.result.status.rawValue) seconds=\(second.secondsText) "
            + "sameAsFirst=\(second.answerSignature == first.answerSignature) answer=\"\(SelfTestText.oneLine(second.answerSignature))\"")
    }

    private func placementLine(_ text: String) {
        emit("placement \(text)")
        PlacementLog.record(text)
    }
}
#endif
