#if DEBUG
// The app's own camera picture (task 44), for the device self test.
//
//   ownPicture   makes the black camera picture on demand and checks that the annotation
//                screen shows a picture through its own drawing. A black round keeps the
//                capture of the scan alive, as the app did before 9004df1: a camera view made
//                then drew black on an iPad Pro (M4), 8 of 8 times. The screen must notice it
//                by itself and switch. Measured in every round:
//                - what RealityKit draws (snapshot of the view), what the user sees (snapshot
//                  of the window region of the view), and the camera image of the frame;
//                - whether the picture on screen is the camera image in its place (agreement
//                  of the two grids, also upside down, to tell a flipped picture);
//                - each drawing of the way, one after the other;
//                - a sampler placed at the cross and saved: where its marker is drawn;
//                - black rounds: whether RealityKit draws a white box in the black state, and
//                  whether a new camera view made now has a picture (way c of the brief);
//                - the screen closed and opened again: the app's picture from the start, and
//                  not drawn twice.
//                A control round last (capture let go, RealityKit's picture fine): whether the
//                window snapshot sees RealityKit's picture, and how both ways line up there.
//                Rounds: -selfTestOwnPictureRounds layerUnderView,sceneBackground,control (default).

import ARKit
import IndoorAirMapperCore
import RealityKit
import SwiftUI

extension DeviceSelfTest {
    static let ownPictureRoundsKey = "selfTestOwnPictureRounds"
    static let defaultOwnPictureRounds = ["layerUnderView", "sceneBackground", "control"]

    private struct PictureReadings {
        var realityKit: Double?
        var screen: Double?
        var camera: Double?
        var agreement: Double?
        var agreementUpsideDown: Double?

        var line: String {
            "realityKit=\(Self.text(realityKit)) screen=\(Self.text(screen)) camera=\(Self.text(camera)) "
                + "agreement=\(Self.text(agreement)) agreementUpsideDown=\(Self.text(agreementUpsideDown))"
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
            manager.ownPictureWay = way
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
            if let way {
                failures += try await checkBlackRound(way: way, projectID: project.id, roomID: scan.model.roomID, title: title)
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

    private func checkBlackRound(way: OwnCameraPicture.Way, projectID: UUID, roomID: UUID, title: String) async throws -> [String] {
        let (model, coordinator, arView) = try await openAnnotation(projectID: projectID, roomID: roomID, title: title)
        var failures: [String] = []
        try await Task.sleep(for: .seconds(1.5))
        emit("\(title) beforeSwitch \(await readPictures(arView).line) verdict=\(coordinator.debugPictureVerdict.rawValue) "
            + "captureAlive=true \(environment.arSessionManager.sessionDescription)")
        let switched = await wait(upTo: 12) { coordinator.pictureSwitch.isDrawing }
        emit("\(title) switched=\(switched) verdict=\(coordinator.debugPictureVerdict.rawValue) picture=\(coordinator.pictureSwitch.recordName) "
            + "arViewLayer=\(type(of: arView.layer)) sublayers=\(arView.layer.sublayers?.map { "\(type(of: $0))" }.joined(separator: ",") ?? "none")")
        if switched {
            failures += try await checkOwnPicture(way: way, model: model, coordinator: coordinator, arView: arView, title: title)
            if way == .layerUnderView {
                await probeEntityInTheBlackState(arView: arView, title: title)
            }
        } else if coordinator.debugPictureVerdict == .fine {
            // Not black this time: nothing to switch. That is a finding, not a fault of the switch.
            emit("\(title) RealityKit's picture was not black, the capture kept alive did not make it black here")
        } else {
            failures.append("\(title): the screen did not switch to its own picture")
        }
        await probeNewCameraView(on: arView, title: title)
        failures += try await closeAndReopen(model: model, projectID: projectID, roomID: roomID, expectsOwnPicture: switched, title: title)
        return failures
    }

    private func checkControlRound(projectID: UUID, roomID: UUID, title: String) async throws -> [String] {
        let (model, coordinator, arView) = try await openAnnotation(projectID: projectID, roomID: roomID, title: title)
        var failures: [String] = []
        _ = await wait(upTo: 8) { coordinator.debugPictureVerdict != .watching }
        // Whether the snapshot of the window sees RealityKit's picture: if it does, "screen"
        // reads like "realityKit" here.
        emit("\(title) realityKitPicture \(await readPictures(arView).line) verdict=\(coordinator.debugPictureVerdict.rawValue) "
            + "drawing=\(coordinator.pictureSwitch.recordName)")
        if coordinator.pictureSwitch.isDrawing {
            failures.append("\(title): the app drew its own picture although RealityKit's was fine")
        }
        for way in OwnCameraPicture.Way.allCases {
            coordinator.debugShow(.own(way))
            failures += try await checkOwnPicture(way: way, model: model, coordinator: coordinator, arView: arView, title: title + " forced=\(way.rawValue)")
        }
        coordinator.debugShow(.realityKit)
        try await Task.sleep(for: .seconds(1))
        emit("\(title) backToRealityKit \(await readPictures(arView).line) picture=\(coordinator.pictureSwitch.recordName)")
        closeAnnotation(model)
        return failures
    }

    // MARK: - Checks

    /// Tries every drawing of the way, keeps the one that agrees best with the camera image,
    /// and places a sampler at the cross with it.
    private func checkOwnPicture(
        way: OwnCameraPicture.Way, model: AnnotateModel, coordinator: AnnotateARView.Coordinator, arView: ARView, title: String
    ) async throws -> [String] {
        var best: (name: String, readings: PictureReadings, apply: () -> Void)?
        for (name, apply) in drawings(of: coordinator) {
            apply()
            try await Task.sleep(for: .seconds(1.5))
            let readings = await readPictures(arView)
            emit("\(title) drawing=\(name) \(readings.line) ownDrawn=\(coordinator.pictureSwitch.takeDrawnFrames())")
            if best == nil || (readings.agreement ?? -2) > (best?.readings.agreement ?? -2) {
                best = (name, readings, apply)
            }
        }
        best?.apply()
        try await Task.sleep(for: .seconds(0.5))
        let cross = try await placeAtTheCross(model: model, arView: arView, title: title)
        let failures = OwnPictureCheck.failures(
            seenBrightness: best?.readings.screen, agreement: best?.readings.agreement, crossOffsetPoints: cross
        )
        emit("\(title) way=\(way.rawValue) best=\(best?.name ?? "none") passed=\(failures.isEmpty) "
            + "failures=\"\(failures.joined(separator: ", "))\"")
        return failures.map { "\(title) \(way.rawValue): \($0)" }
    }

    private func drawings(of coordinator: AnnotateARView.Coordinator) -> [(String, () -> Void)] {
        if let under = coordinator.pictureSwitch.drawer as? CameraPictureUnderView {
            return CameraPictureUnderView.Drawing.allCases.map { drawing in
                (drawing.rawValue, { under.drawing = drawing })
            }
        }
        if let behind = coordinator.pictureSwitch.drawer as? CameraPictureBehindScene {
            return [true, false].map { flipped in
                ("flipped=\(flipped)", { behind.flipsVertically = flipped })
            }
        }
        return []
    }

    /// Places a sampler at the cross through the real placement code, saves it, and returns how
    /// far from the middle of the view the point is drawn, in points: the larger of where
    /// RealityKit draws its marker and where the camera image shows the point.
    private func placeAtTheCross(model: AnnotateModel, arView: ARView, title: String) async throws -> Double? {
        model.choose(.sampler)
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
        let drawnByRealityKit = arView.project(hit).map { hypot($0.x - middle.x, $0.y - middle.y) }
        var inTheImage: Double?
        if let frame = environment.arSessionManager.currentFrameWhileRunning,
           let orientation = arView.window?.windowScene?.interfaceOrientation {
            let point = frame.camera.projectPoint(hit, orientation: orientation, viewportSize: arView.bounds.size)
            inTheImage = Double(hypot(point.x - middle.x, point.y - middle.y))
        }
        model.pendingSampler?.values.samplerID = "OWNPICTURE-\(Int(Date().timeIntervalSince1970) % 100_000)"
        let saved = await model.saveSampler()
        if saved { model.sheet = nil }
        try await Task.sleep(for: .seconds(1))
        let marker = model.annotations.samplers.last.flatMap { model.debugHooks.markerWorldTransforms()[$0.id] }
        let markerOffset = marker.flatMap { arView.project(SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z)) }.map { hypot($0.x - middle.x, $0.y - middle.y) }
        emit("\(title) cross placed=true saved=\(saved) realityKitOffset=\(PictureReadings.text(drawnByRealityKit.map(Double.init))) "
            + "imageOffset=\(PictureReadings.text(inTheImage)) markerOffset=\(PictureReadings.text(markerOffset.map(Double.init)))pt "
            + "position=\(SelfTestText.describe(hit))")
        guard saved, let drawnByRealityKit, let inTheImage else { return nil }
        return max(Double(drawnByRealityKit), inTheImage)
    }

    /// Whether RealityKit draws what is in the scene while its camera picture is black.
    private func probeEntityInTheBlackState(arView: ARView, title: String) async {
        guard let frame = environment.arSessionManager.currentFrameWhileRunning else { return }
        var inFront = matrix_identity_float4x4
        inFront.columns.3 = SIMD4<Float>(0, 0, -0.5, 1)
        let anchor = AnchorEntity(world: frame.camera.transform * inFront)
        anchor.addChild(ModelEntity(mesh: .generateBox(size: 0.8), materials: [UnlitMaterial(color: .white)]))
        arView.scene.addAnchor(anchor)
        try? await Task.sleep(for: .seconds(1))
        let withBox = CameraPictureReading.mean(await CameraPictureReading.snapshotGrid(of: arView))
        arView.scene.removeAnchor(anchor)
        emit("\(title) entityProbe realityKitWithWhiteBox=\(PictureReadings.text(withBox))")
    }

    /// Way c of the brief: a new camera view on the session, made in the black state, on top
    /// of the kept one for two seconds.
    private func probeNewCameraView(on arView: ARView, title: String) async {
        let manager = environment.arSessionManager
        let fresh = ARView(frame: arView.bounds, cameraMode: .ar, automaticallyConfigureSession: false)
        fresh.automaticallyConfigureSession = false
        fresh.session = manager.session
        arView.superview?.addSubview(fresh)
        try? await Task.sleep(for: .seconds(2))
        let brightness = CameraPictureReading.mean(await CameraPictureReading.snapshotGrid(of: fresh))
        fresh.removeFromSuperview()
        try? await Task.sleep(for: .seconds(2))
        emit("\(title) newCameraView brightness=\(PictureReadings.text(brightness)) cameraLiveAfter=\(manager.isCameraLive) "
            + "\(manager.sessionDescription)")
    }

    private func closeAndReopen(model: AnnotateModel, projectID: UUID, roomID: UUID, expectsOwnPicture: Bool, title: String) async throws -> [String] {
        closeAnnotation(model)
        try await Task.sleep(for: .seconds(2))
        let (again, coordinator, arView) = try await openAnnotation(projectID: projectID, roomID: roomID, title: title + " reopened")
        try await Task.sleep(for: .seconds(1.5))
        let pictureLayers = coordinator.debugContainer?.pictureView.layer.sublayers?.count ?? 0
        let anchors = arView.scene.anchors.count
        emit("\(title) reopened drawing=\(coordinator.pictureSwitch.isDrawing) picture=\(coordinator.pictureSwitch.recordName) "
            + "pictureLayers=\(pictureLayers) sceneAnchors=\(anchors) \(await readPictures(arView).line)")
        closeAnnotation(again)
        var failures: [String] = []
        if coordinator.pictureSwitch.isDrawing != expectsOwnPicture {
            failures.append("\(title): the screen opened again did not show the same picture")
        }
        if pictureLayers > 1 {
            failures.append("\(title): the app's picture was added twice")
        }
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

    private func readPictures(_ arView: ARView) async -> PictureReadings {
        let realityKit = await CameraPictureReading.snapshotGrid(of: arView)
        let screen = CameraPictureReading.screenGrid(of: arView)
        var camera: [Double]?
        if let frame = environment.arSessionManager.currentFrameWhileRunning,
           let orientation = arView.window?.windowScene?.interfaceOrientation {
            camera = CameraPictureReading.cameraGrid(of: frame, orientation: orientation, viewSize: arView.bounds.size)
        }
        let upsideDown = screen.map(Self.upsideDown)
        return PictureReadings(
            realityKit: CameraPictureReading.mean(realityKit),
            screen: CameraPictureReading.mean(screen),
            camera: CameraPictureReading.mean(camera),
            agreement: screen.flatMap { screen in camera.flatMap { OwnPictureCheck.agreement(screen, $0) } },
            agreementUpsideDown: upsideDown.flatMap { flipped in camera.flatMap { OwnPictureCheck.agreement(flipped, $0) } }
        )
    }

    private static func upsideDown(_ grid: [Double]) -> [Double] {
        let columns = CameraPictureReading.columns
        return stride(from: grid.count - columns, through: 0, by: -columns).flatMap { grid[$0..<($0 + columns)] }
    }
}
#endif
