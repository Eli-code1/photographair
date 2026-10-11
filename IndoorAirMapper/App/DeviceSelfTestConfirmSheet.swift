#if DEBUG
// Debug builds only. The `confirmSheet` mode of the device self test (task 61). Does the camera
// keep delivering frames while a vent confirm sheet is up over the annotation screen, and does the
// type suggestion arrive?
//
//   xcrun devicectl device process launch --console --device <id> -- <bundle id> -deviceSelfTest confirmSheet
//   add -selfTestConfirmSheetModelRound for a second round that asks the language model while the
//   camera runs, as the app did before task 61 (the evidence for the cause; it does not count for pass)
//
// It scans 13 s, opens the annotation screen, opens the confirm sheet of the first candidate of the
// list (or of a seeded one when the scan found none) for 10 s, closes it, and watches 5 s more.
// Every second one line:
//   confirmSheet round=N way=app|modelWhileCameraRuns phase=open|closed t=S isRunning= frameAge= tracking= frame=
//                suggestion=loading|arrived|none type= source= arrivedAfter=
// At the end of a round: `confirmSheet roundResult ... stalled= suggestionArrived= pass=`, and the flight
// recorder's "suggestion asked" and "suggestion answered" lines say who answered and how long it took.
// Pass: the round of the app has no second with the camera stalled, and the suggestion arrived.
//
// The iPad may stand still. Only the iPad shows the stall: the simulator has no ARKit session.

import ARKit
import Foundation
import IndoorAirMapperCore

extension DeviceSelfTest {
    static let confirmSheetScanSeconds = 13.0
    static let confirmSheetOpenSeconds = 10
    static let confirmSheetClosedSeconds = 5
    static let confirmSheetModelRoundArgument = "-selfTestConfirmSheetModelRound"

    func runConfirmSheet() async throws {
        let manager = environment.arSessionManager
        let suggestions = environment.ventTypeSuggestions
        defer { suggestions.debugAsksModelWhileCameraRuns = false }
        emit("confirmSheet availability=\(suggestions.availability.rawValue) suggestionsOn=\(environment.featureFlags.ventTypeSuggestion) "
            + "detection=\(environment.featureFlags.automaticHVACDetection)")
        let project = try await makeProject()
        let scan = try await scanRoom(named: "Confirm Sheet Check", in: project, captureSeconds: Self.confirmSheetScanSeconds)
        guard case .complete(let completion) = scan.model.phase else {
            throw SelfTestFailure("scan did not complete, phase=\(SelfTestText.describe(scan.model.phase))")
        }
        if completion.placementBlockMessage != nil {
            // The alignment check is not what this mode is about.
            _ = await scan.model.recordChoiceToContinue()
        }
        try await Task.sleep(for: .seconds(3))
        let roomID = scan.model.roomID
        let model = AnnotateModel(projectID: project.id, roomID: roomID, environment: environment)
        annotation = model
        for _ in 0..<15 where !manager.isFrameVerified(for: roomID) {
            try await Task.sleep(for: .seconds(1))
        }
        emit("confirmSheet annotationOpen frameVerified=\(manager.isFrameVerified(for: roomID)) \(manager.sessionDescription)")

        let asksModel = ProcessInfo.processInfo.arguments.contains(Self.confirmSheetModelRoundArgument)
        var failures: [String] = []
        let ways: [Bool] = asksModel ? [false, true] : [false]
        for round in 1...ways.count {
            let modelWhileCameraRuns = ways[round - 1]
            let result = try await confirmSheetRound(round, modelWhileCameraRuns: modelWhileCameraRuns, model: model, projectID: project.id, roomID: roomID)
            if !modelWhileCameraRuns {
                if result.stalled { failures.append("round \(round): the camera stalled while the sheet was up") }
                if !result.arrived { failures.append("round \(round): the suggestion did not arrive") }
            }
            try await Task.sleep(for: .seconds(3))
        }
        model.close()
        annotation = nil
        manager.suspendForScreenClose()
        scan.model.closeAfterCompletion()
        dismissScanFlow()
        if !failures.isEmpty {
            throw SelfTestFailure(failures.joined(separator: "; "))
        }
    }

    private func confirmSheetRound(
        _ round: Int, modelWhileCameraRuns: Bool, model: AnnotateModel, projectID: UUID, roomID: UUID
    ) async throws -> (stalled: Bool, arrived: Bool) {
        let manager = environment.arSessionManager
        let suggestions = environment.ventTypeSuggestions
        suggestions.debugAsksModelWhileCameraRuns = modelWhileCameraRuns
        suggestions.clearCache()
        let way = modelWhileCameraRuns ? "modelWhileCameraRuns" : "app"
        let review = HVACCandidateReviewModel(projectID: projectID, roomID: roomID, environment: environment, editor: model.editor, confirmGate: model.candidateConfirmGate)
        await review.load()
        let rows = review.list.likely + review.list.lessLikely
        let row = rows.first ?? Self.seededConfirmRow()
        emit("confirmSheet round=\(round) way=\(way) candidate=\(rows.isEmpty ? "seeded" : "found") rows=\(rows.count) "
            + "picture=\(review.pictures[row.id] != nil) place=\"\(row.placeAndSizeText)\"")

        // What a tap on the outline does (AnnotateModel.tapHighlight), with this row.
        model.candidateReview = review
        model.markedRow = row
        model.sheet = .markedCandidate
        let asking = Task { await review.loadSuggestion(for: row) }
        var stalled = false
        var arrivedAfter: Int?
        for second in 1...(Self.confirmSheetOpenSeconds + Self.confirmSheetClosedSeconds) {
            try await Task.sleep(for: .seconds(1))
            if second == Self.confirmSheetOpenSeconds + 1 {
                model.sheet = nil
            }
            let state = review.suggestionState(for: row.id)
            if state.suggestion != nil, arrivedAfter == nil { arrivedAfter = second }
            stalled = stalled || !manager.isCameraLive
            emit("confirmSheet round=\(round) way=\(way) phase=\(second <= Self.confirmSheetOpenSeconds ? "open" : "closed") t=\(second) "
                + "isRunning=\(manager.isCameraRunning) frameAge=\(manager.newestFrameAgeSeconds.map { String(format: "%.2f", $0) } ?? "none") "
                + "tracking=\(String(describing: manager.trackingCondition)) frame=\(manager.worldFrameState.rawValue) "
                + "suggestion=\(state.suggestion != nil ? "arrived" : (state.isLoading ? "loading" : "none")) "
                + "type=\(state.suggestion?.suggestedType.rawValue ?? "none") source=\(state.suggestion?.source.rawValue ?? "none") "
                + "arrivedAfter=\(arrivedAfter.map { "\($0)s" } ?? "none")")
        }
        await asking.value
        let arrived = arrivedAfter != nil
        emit("confirmSheet roundResult round=\(round) way=\(way) stalled=\(stalled) suggestionArrived=\(arrived) "
            + "arrivedAfter=\(arrivedAfter.map { "\($0)s" } ?? "none") counts=\(!modelWhileCameraRuns) pass=\(!stalled && arrived) \(manager.sessionDescription)")
        return (stalled, arrived)
    }

    /// A wall grille like the owner's (task 61): 0.32 by 0.13 m on an upper wall, without a picture.
    private static func seededConfirmRow() -> HVACCandidateRow {
        let candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.2, z: -1.5), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.32, heightMeters: 0.13, observationCount: 8, positionSpreadMeters: 0.04,
            meanPlaneFitErrorMeters: 0.002, meanGrilleScore: 0.13, firstSeen: 0, lastSeen: 2, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        let score = HVACCandidateScore(total: 50, level: .medium, surfaceContext: .upperWall)
        return HVACCandidateRow(
            candidate: candidate, score: score, contextText: "Upper wall", placeAndSizeText: "Upper wall, 0.32 by 0.13 m",
            confidenceText: "Possible"
        )
    }
}
#endif
