#if DEBUG
// The app's own camera picture (task 44), for the device self test.
//
//   ownPicture   makes the black camera picture on demand and checks that the annotation
//                screen shows a picture through its own drawing. A black round keeps the
//                capture of the scan alive, as the app did before 9004df1. Measured on the
//                owner's iPad Pro 12.9 on 2026-09-30: that makes a later scan of a launch
//                black, not the first. So the rounds start with a control (capture let go,
//                RealityKit's picture fine), and the black state falls on the rounds after it.
//                Measured in every round:
//                - what RealityKit draws (snapshot of the view), what the user sees (snapshot
//                  of the window region of the view), and the camera image of the frame;
//                - whether the picture on screen is the camera image in its place (agreement
//                  of the two grids, also upside down, to tell a flipped picture);
//                - whether the picture is renewed: the frame drawn last is the newest frame;
//                - a sampler placed at the cross and saved: where its marker is drawn; then
//                  points at the four corners of the picture, where RealityKit draws them and
//                  where the picture shows them. The test samplers are deleted afterwards,
//                  because a marker 0.3 m in front of an iPad that stands still covers the
//                  middle of the picture and every reading after it;
//                - the screen closed and opened again: the app's picture from the start,
//                  renewed, and not drawn twice. Read twice, two seconds apart.
//                Rounds: -selfTestOwnPictureRounds control,layerUnderView,layerUnderView (default).

import ARKit
import IndoorAirMapperCore
import RealityKit
import SwiftUI

extension DeviceSelfTest {
    static let ownPictureRoundsKey = "selfTestOwnPictureRounds"
    static let defaultOwnPictureRounds = ["control", "layerUnderView", "layerUnderView"]
    /// Where the corner points are aimed, as points of the view from 0 to 1.
    static let cornerViewPoints = [CGPoint(x: 0.15, y: 0.2), CGPoint(x: 0.85, y: 0.2), CGPoint(x: 0.15, y: 0.8), CGPoint(x: 0.85, y: 0.8)]

    private struct PictureReadings {
        var realityKit: Double?
        var screen: Double?
        var camera: Double?
        var agreement: Double?
        var agreementUpsideDown: Double?
        /// Seconds between the frame the app drew last and the newest frame, nil while RealityKit's picture is shown.
        var ownPictureAge: Double?

        var line: String {
            "realityKit=\(Self.text(realityKit)) screen=\(Self.text(screen)) camera=\(Self.text(camera)) "
                + "agreement=\(Self.text(agreement)) agreementUpsideDown=\(Self.text(agreementUpsideDown)) ownPictureAge=\(Self.text(ownPictureAge))s"
        }

        /// The picture drawn last may be one frame behind the newest, at 60 frames a second.
        static let renewedWithinSeconds = 0.1

        var isRenewed: Bool {
            (ownPictureAge ?? .infinity) <= Self.renewedWithinSeconds
        }

        static func text(_ value: Double?) -> String {
            value.map { String(format: "%.3f", $0) } ?? "none"
        }
    }

    func runOwnPicture() async throws {
        let project = try await makeProject()
        let manager = environment.arSessionManager
        let requested = UserDefaults.standard.string(forKey: Self.ownPictureRoundsKey)?.split(separator: ",").map(String.init)
        let rounds = requested ?? Self.defaultOwnPictureRounds
        emit("ownPicture rounds=\(rounds.joined(separator: ","))")
        var failures: [String] = []
        for (index, round) in rounds.enumerated() {
            let way = OwnCameraPicture.Way(rawValue: round)
            guard way != nil || round == "control" else {
                throw SelfTestFailure("unknown round \(round)")
            }
            let title = "ownPicture round=\(index + 1) kind=\(round)"
            manager.ownPictureWay = way ?? .layerUnderView
            manager.drawsOwnPictureAlways = false
            let scan = try await scanRoom(named: "Own Picture \(index + 1) \(round)", in: project, captureSeconds: 13) { model in
                model.debugKeepsCaptureAlive = way != nil
            }
            guard case .complete(let completion) = scan.model.phase else {
                throw SelfTestFailure("\(title): scan did not complete, phase=\(SelfTestText.describe(scan.model.phase))")
            }
            if completion.placementBlockMessage != nil {
                _ = await scan.model.recordChoiceToContinue()
            }
            try await Task.sleep(for: .seconds(3))
            if way != nil {
                failures += try await checkBlackRound(projectID: project.id, roomID: scan.model.roomID, title: title)
            } else {
                failures += try await checkControlRound(projectID: project.id, roomID: scan.model.roomID, title: title)
            }
            scan.model.closeAfterCompletion()
            dismissScanFlow()
            try await Task.sleep(for: .seconds(1))
            environment.hvacPipeline.stop()
            manager.endRoom()
            try await Task.sleep(for: .seconds(3))
        }
        manager.ownPictureWay = OwnCameraPicture.way(arguments: ProcessInfo.processInfo.arguments)
        if !failures.isEmpty {
            throw SelfTestFailure(failures.joined(separator: "; "))
        }
    }

    // MARK: - Rounds

    private func checkBlackRound(projectID: UUID, roomID: UUID, title: String) async throws -> [String] {
        let (model, coordinator, arView) = try await openAnnotation(projectID: projectID, roomID: roomID, title: title)
        var failures: [String] = []
        try await Task.sleep(for: .seconds(1.5))
        emit("\(title) beforeSwitch \(await readPictures(arView, coordinator: coordinator).line) "
            + "verdict=\(coordinator.debugPictureVerdict.rawValue) captureAlive=true \(environment.arSessionManager.sessionDescription)")
        let switched = await wait(upTo: 12) { coordinator.pictureSwitch.isDrawing }
        emit("\(title) switched=\(switched) verdict=\(coordinator.debugPictureVerdict.rawValue) picture=\(coordinator.pictureSwitch.recordName)")
        if switched {
            failures += try await checkOwnPicture(model: model, coordinator: coordinator, arView: arView, title: title)
        } else if coordinator.debugPictureVerdict == .fine {
            // Not black this time: nothing to switch. That is a finding, not a fault of the switch.
            emit("\(title) RealityKit's picture was not black, the capture kept alive did not make it black here")
        } else {
            failures.append("\(title): the screen did not switch to its own picture")
        }
        failures += try await closeAndReopen(model: model, projectID: projectID, roomID: roomID, expectsOwnPicture: switched, title: title)
        return failures
    }

    private func checkControlRound(projectID: UUID, roomID: UUID, title: String) async throws -> [String] {
        let (model, coordinator, arView) = try await openAnnotation(projectID: projectID, roomID: roomID, title: title)
        var failures: [String] = []
        _ = await wait(upTo: 8) { coordinator.debugPictureVerdict != .watching }
        // Whether the snapshot of the window sees RealityKit's picture: it does when "screen"
        // reads like "realityKit" here. Measured 2026-09-30: 0.467 against 0.492.
        emit("\(title) realityKitPicture \(await readPictures(arView, coordinator: coordinator).line) "
            + "verdict=\(coordinator.debugPictureVerdict.rawValue) picture=\(coordinator.pictureSwitch.recordName)")
        if coordinator.pictureSwitch.isDrawing {
            failures.append("\(title): the app drew its own picture although RealityKit's was fine")
        }
        coordinator.debugShow(.own(.layerUnderView))
        failures += try await checkOwnPicture(model: model, coordinator: coordinator, arView: arView, title: title + " forced")
        coordinator.debugShow(.realityKit)
        try await Task.sleep(for: .seconds(1))
        // The switch back must leave RealityKit's picture as it was before.
        let back = await readPictures(arView, coordinator: coordinator)
        emit("\(title) backToRealityKit \(back.line) picture=\(coordinator.pictureSwitch.recordName)")
        if (back.agreement ?? -1) < OwnPictureCheck.agreementAtLeast {
            failures.append("\(title): RealityKit's picture is not in its place after the switch back")
        }
        closeAnnotation(model)
        return failures
    }

    // MARK: - Checks

    private func checkOwnPicture(
        model: AnnotateModel, coordinator: AnnotateARView.Coordinator, arView: ARView, title: String
    ) async throws -> [String] {
        try await Task.sleep(for: .seconds(1.5))
        let readings = await readPictures(arView, coordinator: coordinator)
        emit("\(title) ownPicture \(readings.line) renewed=\(readings.isRenewed) ownDrawn=\(coordinator.pictureSwitch.takeDrawnFrames())")
        let cross = try await placeAtTheCross(model: model, arView: arView, title: title)
        let corners = cornerOffsets(arView: arView, title: title)
        await deleteTestSamplers(model: model, title: title)
        var failures = OwnPictureCheck.failures(
            seenBrightness: readings.screen, agreement: readings.agreement, crossOffsetPoints: cross.map { max($0, corners ?? 0) }
        )
        if !readings.isRenewed {
            failures.append("the app's picture is not renewed")
        }
        emit("\(title) passed=\(failures.isEmpty) failures=\"\(failures.joined(separator: ", "))\"")
        return failures.map { "\(title): \($0)" }
    }

    /// Places a sampler at the cross through the real placement code, saves it, and returns how
    /// far from the middle of the view the point is drawn, in points: the larger of where
    /// RealityKit draws it and where the camera image shows it.
    private func placeAtTheCross(model: AnnotateModel, arView: ARView, title: String) async throws -> Double? {
        model.choose(.sampler)
        model.chooseSamplerType(model.preselectedSamplerType)
        var placed = false
        for _ in 1...5 {
            model.message = nil
            model.place()
            if model.sheet == .samplerForm { placed = true; break }
            try await Task.sleep(for: .seconds(1))
        }
        guard placed, let hit = model.pendingSampler?.hit.position else {
            emit("\(title) cross placed=false message=\"\(SelfTestText.oneLine(model.message ?? "none"))\"")
            model.discardPending()
            return nil
        }
        let middle = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        let offsets = offsets(of: hit, from: middle, arView: arView)
        model.pendingSampler?.values.samplerID = "OWNPICTURE-\(Int(Date().timeIntervalSince1970) % 100_000)"
        let saved = await model.saveSampler()
        if saved { model.sheet = nil }
        try await Task.sleep(for: .seconds(1))
        let marker = model.annotations.samplers.last.flatMap { model.debugHooks.markerWorldTransforms()[$0.id] }
        let markerOffset = marker.flatMap { arView.project(SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z)) }
            .map { Double(hypot($0.x - middle.x, $0.y - middle.y)) }
        emit("\(title) cross placed=true saved=\(saved) realityKitOffset=\(PictureReadings.text(offsets?.realityKit)) "
            + "imageOffset=\(PictureReadings.text(offsets?.image)) markerOffset=\(PictureReadings.text(markerOffset))pt "
            + "position=\(SelfTestText.describe(hit))")
        guard saved, let offsets else { return nil }
        return max(offsets.realityKit, offsets.image)
    }

    /// Points near the four corners of the view, found with the app's raycaster: how far from
    /// the aimed point RealityKit draws them (where markers are) and the picture shows them.
    /// A picture that is a little too large or cut differently shows here, not at the cross.
    /// Returns the largest offset, nil when no corner was hit.
    private func cornerOffsets(arView: ARView, title: String) -> Double? {
        guard let frame = environment.arSessionManager.currentFrameWhileRunning,
              let orientation = arView.window?.windowScene?.interfaceOrientation else { return nil }
        let size = arView.bounds.size
        let viewToImage = frame.displayTransform(for: orientation, viewportSize: size).inverted()
        var largest: Double?
        for corner in Self.cornerViewPoints {
            let aimed = CGPoint(x: corner.x * size.width, y: corner.y * size.height)
            guard case .success(let hit) = environment.raycaster.raycast(normalizedImagePoint: corner.applying(viewToImage)),
                  let offsets = offsets(of: hit.position, from: aimed, arView: arView) else {
                emit("\(title) corner=\(corner.x),\(corner.y) hit=false")
                continue
            }
            emit("\(title) corner=\(corner.x),\(corner.y) realityKitOffset=\(PictureReadings.text(offsets.realityKit)) "
                + "imageOffset=\(PictureReadings.text(offsets.image))pt")
            largest = max(largest ?? 0, offsets.realityKit, offsets.image)
        }
        return largest
    }

    private func offsets(of position: SIMD3<Float>, from aimed: CGPoint, arView: ARView) -> (realityKit: Double, image: Double)? {
        guard let drawn = arView.project(position), let frame = environment.arSessionManager.currentFrameWhileRunning,
              let orientation = arView.window?.windowScene?.interfaceOrientation else { return nil }
        let shown = frame.camera.projectPoint(position, orientation: orientation, viewportSize: arView.bounds.size)
        return (Double(hypot(drawn.x - aimed.x, drawn.y - aimed.y)), Double(hypot(shown.x - aimed.x, shown.y - aimed.y)))
    }

    /// Through the same call as the Delete action of the selection panel.
    private func deleteTestSamplers(model: AnnotateModel, title: String) async {
        for sampler in model.annotations.samplers where sampler.samplerID.hasPrefix("OWNPICTURE-") {
            model.select(annotationID: sampler.id)
            await model.deleteSelected()
        }
        try? await Task.sleep(for: .seconds(1))
        emit("\(title) testSamplersDeleted left=\(model.annotations.samplers.count)")
    }

    private func closeAndReopen(model: AnnotateModel, projectID: UUID, roomID: UUID, expectsOwnPicture: Bool, title: String) async throws -> [String] {
        closeAnnotation(model)
        try await Task.sleep(for: .seconds(2))
        let (again, coordinator, arView) = try await openAnnotation(projectID: projectID, roomID: roomID, title: title + " reopened")
        var failures: [String] = []
        for reading in 1...2 {
            try await Task.sleep(for: .seconds(reading == 1 ? 1.5 : 2))
            let pictureLayers = coordinator.debugContainer?.pictureView.layer.sublayers?.count ?? 0
            let readings = await readPictures(arView, coordinator: coordinator)
            emit("\(title) reopened reading=\(reading) drawing=\(coordinator.pictureSwitch.isDrawing) picture=\(coordinator.pictureSwitch.recordName) "
                + "pictureLayers=\(pictureLayers) sceneAnchors=\(arView.scene.anchors.count) \(readings.line) renewed=\(readings.isRenewed)")
            if coordinator.pictureSwitch.isDrawing != expectsOwnPicture {
                failures.append("\(title) reading \(reading): the screen opened again did not show the same picture")
            }
            if pictureLayers > 1 {
                failures.append("\(title) reading \(reading): the app's picture was added twice")
            }
            if (readings.agreement ?? -1) < OwnPictureCheck.agreementAtLeast {
                failures.append("\(title) reading \(reading): the picture opened again is not the camera image in its place")
            }
            if expectsOwnPicture, !readings.isRenewed {
                failures.append("\(title) reading \(reading): the app's picture opened again is not renewed")
            }
        }
        closeAnnotation(again)
        return failures
    }

    // MARK: - Helpers

    private func openAnnotation(projectID: UUID, roomID: UUID, title: String) async throws -> (AnnotateModel, AnnotateARView.Coordinator, ARView) {
        let model = AnnotateModel(projectID: projectID, roomID: roomID, environment: environment)
        annotation = model
        let ready = await wait(upTo: 20) { !model.isPreparing && model.isPlacementAllowedNow }
        emit("\(title) annotationOpened ready=\(ready) viewsMade=\(environment.arSessionManager.cameraViewsMade)")
        guard let coordinator = AnnotateARView.Coordinator.debugCurrent, let arView = coordinator.debugArView else {
            throw SelfTestFailure("\(title): the annotation screen has no camera view")
        }
        return (model, coordinator, arView)
    }

    private func closeAnnotation(_ model: AnnotateModel) {
        model.close()
        annotation = nil
        environment.arSessionManager.suspendForScreenClose()
    }

    private func readPictures(_ arView: ARView, coordinator: AnnotateARView.Coordinator) async -> PictureReadings {
        let realityKit = await CameraPictureReading.snapshotGrid(of: arView)
        let screen = CameraPictureReading.screenGrid(of: arView)
        var camera: [Double]?
        var ownPictureAge: Double?
        if let frame = environment.arSessionManager.currentFrameWhileRunning,
           let orientation = arView.window?.windowScene?.interfaceOrientation {
            camera = CameraPictureReading.cameraGrid(of: frame, orientation: orientation, viewSize: arView.bounds.size)
            ownPictureAge = coordinator.pictureSwitch.lastDrawnFrameTime.map { frame.timestamp - $0 }
        }
        let upsideDown = screen.map(Self.upsideDown)
        return PictureReadings(
            realityKit: CameraPictureReading.mean(realityKit),
            screen: CameraPictureReading.mean(screen),
            camera: CameraPictureReading.mean(camera),
            agreement: screen.flatMap { screen in camera.flatMap { OwnPictureCheck.agreement(screen, $0) } },
            agreementUpsideDown: upsideDown.flatMap { flipped in camera.flatMap { OwnPictureCheck.agreement(flipped, $0) } },
            ownPictureAge: ownPictureAge
        )
    }

    private static func upsideDown(_ grid: [Double]) -> [Double] {
        let columns = CameraPictureReading.columns
        return stride(from: grid.count - columns, through: 0, by: -columns).flatMap { grid[$0..<($0 + columns)] }
    }
}
#endif
