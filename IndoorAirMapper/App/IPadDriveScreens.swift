#if DEBUG
// Debug builds only. The `screens` scenario of the iPad's drive: the real views at the iPad's real size,
// each rendered to a PNG in Documents/ipad-drive-shots. What's seeded is made up here (the readings, the
// pictures); no camera picture is among the seeds. A shot over the live camera has a second file,
// `-overlay`, with the camera hidden: that one shows the layout with nothing of the room in it.

import ARKit
import CoreImage
import IndoorAirMapperCore
import RealityKit
import SwiftUI
import UIKit

extension IPadDrive {
    private static var shotsFolder: URL {
        documents.appendingPathComponent("ipad-drive-shots", isDirectory: true)
    }

    func runScreens() async throws {
        try FileManager.default.createDirectory(at: Self.shotsFolder, withIntermediateDirectories: true)
        reportWindow()

        show(ConsentView())
        await shot("consent")

        let (project, room) = try await makeRoom(named: "Drive Screens")
        guard let directory = await store.roomDirectoryURL(projectID: project.id, roomID: room.id) else {
            fail("the temporary store", "the room has no folder")
            return
        }
        let session = try seedReading(roomID: room.id, directory: directory)
        let model = RoomSensorModel(projectID: project.id, roomID: room.id, store: store, scanner: environment.co2Sensors) {}
        await model.load()
        check(model.pastSessions.count == 1, "the seeded reading loads", "pastSessions=\(model.pastSessions.count) readings=\(model.readings.count)")

        show(NavigationStack { CO2PageView(projectID: project.id, roomID: room.id, model: model, canPlaceWithCamera: true) })
        await shot("co2-page")
        model.pageDisappeared()

        show(NavigationStack { CO2SessionDetailView(model: model, sessionID: session.id) })
        await pause(1)
        await shot("fresh-air-top")
        scrollToTheEnd()
        await shot("fresh-air-result-beta-closed")
        show(NavigationStack { CO2SessionDetailView(model: model, sessionID: session.id) }.environment(\.ipadDriveOpensBeta, true))
        await pause(1.5)
        scrollToTheEnd()
        await shot("fresh-air-result-beta-open")

        try seedPictures(directory: directory)
        show(PictureReviewView(directory: directory, sendingToLab: environment.syncEngine.sendsToLab, onDone: {}))
        // The real people and text checks look at each picture.
        await pause(25)
        await shot("check-pictures")
        show(nil)

        guard await cameraIsAllowed() else { return }
        try await shootThePrivacyLine()
        await pause(3)
        try await shootThePlacementScreen()
    }

    private func reportWindow() {
        guard let window = keyWindow else {
            fail("the window", "there is none")
            return
        }
        note("the window", "points=\(Int(window.bounds.width))x\(Int(window.bounds.height)) scale=\(window.traitCollection.displayScale) orientation=\(window.windowScene?.interfaceOrientation.rawValue ?? 0)")
    }

    // MARK: The camera screens

    /// The real scan flow and RoomPlan's real capture. Detection is on for this screen only, because the
    /// line shows only when the scan looks at or keeps pictures (`ScanPrivacyNote`).
    private func shootThePrivacyLine() async throws {
        let (project, room) = try await makeRoom(named: "Drive Scan")
        environment.featureFlags.automaticHVACDetection = true
        defer { environment.featureFlags.automaticHVACDetection = false }
        let model = ScanFlowModel(projectID: project.id, roomID: room.id, environment: environment)
        show(ScanFlowView(projectID: project.id, roomID: room.id, model: model))
        await pause(1)
        await model.start()
        let capturing = await wait(upTo: 15) { model.phase == .capturing && model.captureHasStarted }
        check(capturing, "the scan's capture runs", "phase=\(model.phase) tracking=\(manager.trackingCondition.rawValue)")
        await pause(5)
        note("the scan's line", "text=\"\(ScanPrivacyNote.text)\" shows=\(ScanPrivacyNote.appliesToScan(savesScanPictures: model.savesDatasetFrames, searchesForVents: model.searchesForHVAC))")
        await cameraShot("scan-privacy-line")
        model.cancel()
        show(nil)
        let directory = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let thumbnails = directory.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.appendingPathComponent("candidate-thumbnails").path).count } ?? 0
        note("camera pictures the scan's detection kept in the temporary store", "thumbnails=\(thumbnails)")
    }

    /// The real placement screen of the CO2 page. Task b91: the camera shows green patches on furniture tops where
    /// the sensor can go (no amber zones, no head-height stripe).
    private func shootThePlacementScreen() async throws {
        guard let room = try await startARRoom(named: "Drive Placement") else { return }
        await furnishForTheSpots(projectID: room.project.id, roomID: room.room.id)
        let model = AnnotateModel(projectID: room.project.id, roomID: room.room.id, environment: environment)
        model.placesCO2Sensor = { _ in }
        model.mode = .placingCO2Sensor
        show(AnnotateView(projectID: room.project.id, roomID: room.room.id, model: model))
        let open = await wait(upTo: 30) { !model.isPreparing && model.isPlacementAllowedNow }
        check(open, "placing opens for the shot", "status=\"\(model.placementStatusMessage ?? "none")\"")
        // Fix round 1: the spots are worked out after the screen opens, and drawn when they arrive.
        let ready = await wait(upTo: 15) { model.sensorZones != nil }
        check(ready, "the sensor spots are worked out", "aim=\"" + (model.sensorAim?.line ?? "none") + "\"")
        await pause(2)
        let spots = model.sensorZones?.spots
        // Fix round 1: whether the made-up desk gets green depends on where the iPad faces (a near wall puts it
        // outside the room), so that is a note. What must hold on a correct build is that something is drawn in the
        // scene, a patch or the marked spot. The shots are for the controller's eye, not judged by their pixels.
        note("the made-up desk's green", "zones=\(model.sensorZones?.zones.count ?? 0) " + (spots.map(AnnotateModel.spotFacts) ?? "no spots")
             + " aim=\"" + (model.sensorAim?.line ?? "none") + "\"")
        let keptView = AnnotateARView.Coordinator.debugCurrent?.debugArView
        let drawn = keptView.map { Self.sensorSpotEntities(in: $0.scene.anchors.compactMap { $0 as? Entity }) }
        let expected = spots?.drawings.count ?? 0
        if let drawn {
            check(drawn > 0 && drawn == expected, "the sensor spots are in the scene", "entities=\(drawn) drawings=\(expected)")
        } else {
            note("the sensor spots are in the scene", "the camera view wasn't found, so not counted")
        }
        await cameraShot("co2-placement")
        // Fix round 2 of task b89: real surfaces in front of a spot hide it, only while placing.
        let occlusionWhilePlacing = keptView?.environment.sceneUnderstanding.options.contains(.occlusion)
        note("occlusion of the sensor spots", "whilePlacing=\(occlusionWhilePlacing.map(String.init) ?? "view not found")")
        // The iPad may stand too close to anything to measure (aim="none"), so these shots judge made-up points
        // instead. Debug builds only; a person always sees the real aim.
        if let point = spots?.best?.points.first {
            model.debugAimPoint = point
            await pause(1.5)
            let goodLine = model.sensorAim?.line ?? "none"
            check(goodLine == SensorSpotText.good, "the aim marker over the green patch", "aim=\"" + goodLine + "\"")
            await cameraShot("co2-placement-good")
            model.debugAimPoint = nil
        } else {
            note("the aim marker over the green patch", "the made-up desk has no patch")
        }
        // A made-up point 0.75 m above the made-up chair, inside its metre: the marker says what to move from.
        if case .grownBox(let chair, _, _)? = model.sensorZones?.zones.first(where: { $0.thing == .chair })?.shape {
            model.debugAimPoint = chair.position + SIMD3(0, 0.75, 0)
            await pause(1.5)
            let madeUpLine = model.sensorAim?.line ?? "none"
            check(madeUpLine == SensorSpotText.fartherFrom(.chair), "the aim marker at a made-up point by the chair",
                  "aim=\"" + madeUpLine + "\" nearZone=\(model.sensorAim?.nearestZoneID != nil)")
            await cameraShot("co2-placement-aim")
            model.debugAimPoint = nil
        } else {
            note("the aim marker at a made-up point by the chair", "the made-up chair has no zone")
        }
        // Task b91: with the desk moved beside the chair no top passes, and one spot is still marked.
        if await moveTheDeskBesideTheChair(projectID: room.project.id, roomID: room.room.id) {
            await model.debugRemakeSensorZones()
            await pause(1)
            let fallback = model.sensorZones?.spots.fallback
            let facts = model.sensorZones.map { AnnotateModel.spotFacts($0.spots) } ?? "no spots"
            check(fallback != nil && model.sensorZones?.spots.patches.isEmpty == true, "one spot marked when no top passes", facts)
            if let fallback {
                model.debugAimPoint = fallback.position
                await pause(1.5)
                let bestLine = model.sensorAim?.line ?? "none"
                check(bestLine == SensorSpotText.bestInRoom, "the aim marker over the marked spot", "aim=\"" + bestLine + "\" on=\(fallback.objectID == nil ? "floor" : "top")")
                await cameraShot("co2-placement-best-spot")
                model.debugAimPoint = nil
            }
        }
        model.close()
        await controller.closeCameraScreen(.annotationClosed, projectID: room.project.id, roomID: room.room.id)
        show(nil)
        // Fix round 1 of task b89: nothing drawn for the sensor stays on the room's kept camera view.
        await pause(1)
        if let keptView {
            let left = Self.sensorSpotEntities(in: keptView.scene.anchors.compactMap { $0 as? Entity })
            check(left == 0, "no sensor spots left after the screen closes", "left=\(left)")
            let occlusionAfter = keptView.environment.sceneUnderstanding.options.contains(.occlusion)
            note("occlusion of the sensor spots", "whilePlacing=\(occlusionWhilePlacing.map(String.init) ?? "view not found") afterTheScreenClosed=\(occlusionAfter)")
        } else {
            note("no sensor spots left after the screen closes", "the camera view wasn't found, so not counted")
        }
    }

    /// Every drawn patch of the spots, anywhere under `entities`.
    private static func sensorSpotEntities(in entities: [Entity]) -> Int {
        entities.reduce(0) { count, entity in
            count + (entity.name.hasPrefix(SensorZoneRenderer.spotPrefix) ? 1 : 0) + sensorSpotEntities(in: entity.children.map { $0 })
        }
    }

    /// Task b91: the made-up desk moves to 0.3 m beside the made-up chair, so all of its top is within a metre of it.
    private func moveTheDeskBesideTheChair(projectID: UUID, roomID: UUID) async -> Bool {
        guard var geometry = (try? await store.loadGeometry(projectID: projectID, roomID: roomID)) ?? nil,
              let chair = geometry.objects.first(where: { $0.category == "chair" }),
              let desk = geometry.objects.firstIndex(where: { $0.category == "table" }) else {
            note("one spot marked when no top passes", "no made-up chair or desk")
            return false
        }
        let at = chair.transform.position + SIMD3(0.3 + 0.25 + 0.3, 0, 0)
        do {
            geometry.objects[desk].transform = try SpatialTransform(translation: SIMD3(at.x, chair.transform.position.y - 0.45 + 0.375, at.z))
            geometry.objects[desk].dimensions = CodableVector3(x: 0.6, y: 0.75, z: 0.5)
            try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
            return true
        } catch {
            note("one spot marked when no top passes", "not saved: \(String(describing: error))")
            return false
        }
    }

    /// Task b89: the drive's room is walls and a floor from the planes the camera found, with nothing in it. A
    /// made-up chair on the floor ahead and to the left of the camera, a supply vent high ahead and to the right,
    /// and (task b91) a made-up desk ahead and to the right under the vent's metre, so the `co2-placement` shot has a
    /// green patch. Only this made-up room gets them.
    private func furnishForTheSpots(projectID: UUID, roomID: UUID) async {
        guard let camera = manager.currentFrameWhileRunning?.camera.transform,
              var geometry = (try? await store.loadGeometry(projectID: projectID, roomID: roomID)) ?? nil else {
            note("things for the sensor spots", "no camera or no room model, so the shot has no tops")
            return
        }
        let position = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
        var ahead = -SIMD3(camera.columns.2.x, 0, camera.columns.2.z)
        guard simd_length(ahead) > 0.1 else {
            note("things for the sensor spots", "the camera looks straight up or down")
            return
        }
        ahead = simd_normalize(ahead)
        let right = simd_cross(ahead, SIMD3(0, 1, 0))
        let floorY = geometry.spatialContext.floorY ?? (position.y - 1.3)
        let chairAt = position + ahead * 2.0 - right * 0.7
        let ventAt = position + ahead * 2.2 + right * 0.9
        let deskAt = position + ahead * 1.6 + right * 0.9
        do {
            geometry.objects.append(RoomObject(
                category: "chair", transform: try SpatialTransform(translation: SIMD3(chairAt.x, floorY + 0.45, chairAt.z)),
                dimensions: CodableVector3(x: 0.5, y: 0.9, z: 0.5)
            ))
            geometry.objects.append(RoomObject(
                category: "table", transform: try SpatialTransform(translation: SIMD3(deskAt.x, floorY + 0.375, deskAt.z)),
                dimensions: CodableVector3(x: 1.0, y: 0.75, z: 0.6)
            ))
            try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
            var annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
            let now = Date()
            annotations.hvac.append(HVACAnnotation(
                type: .supply, transform: try SpatialTransform(translation: SIMD3(ventAt.x, floorY + 2.3, ventAt.z)),
                widthMeters: 0.4, heightMeters: 0.2, detectionMethod: .manual, userConfirmed: true, createdAt: now, updatedAt: now,
                provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .manual, estimated: true)
            ))
            try await store.saveAnnotations(annotations, projectID: projectID)
            note("things for the sensor spots", "a made-up chair 2 m ahead and to the left, a made-up desk 1.6 m ahead and to the right, a made-up supply above and behind it")
        } catch {
            note("things for the sensor spots", "not saved: \(String(describing: error))")
        }
    }

    // MARK: The shots

    private var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
    }

    private func render(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.traitCollection.displayScale
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// Saves a picture of the screen. `settle` gives the view time to lay out and draw.
    private func shot(_ name: String, settle: Double = 2) async {
        await pause(settle)
        guard let window = keyWindow else {
            fail("shot \(name)", "no window")
            return
        }
        let reading = save(render(window), as: name)
        let isDrawn = reading.map { $0.spread > 0.02 } ?? false
        check(isDrawn, "shot \(name)", shotFacts(name, reading, window))
    }

    /// Three readings of the same screen: the window as it draws itself, the same with the camera
    /// hidden, and when the first has no camera in it, the camera image with the overlay on top.
    private func cameraShot(_ name: String, settle: Double = 2) async {
        await pause(settle)
        guard let window = keyWindow else {
            fail("shot \(name)", "no window")
            return
        }
        let plain = render(window)
        let cameraViews = Self.views(in: window).filter { $0 is ARView || String(describing: type(of: $0)).contains("RoomCaptureView") }
        cameraViews.forEach { $0.isHidden = true }
        let overlay = render(window)
        cameraViews.forEach { $0.isHidden = false }

        let overlayReading = save(overlay, as: name + "-overlay")
        let plainGrid = Self.grid(of: plain)
        let overlayGrid = Self.grid(of: overlay)
        let difference = zip(plainGrid, overlayGrid).map { abs($0 - $1) }.reduce(0, +) / Double(max(plainGrid.count, 1))
        let windowDrewTheCamera = difference > 0.01
        var mode = "window"
        var final = plain
        if !windowDrewTheCamera, let composed = compose(overlay: overlay, in: window) {
            final = composed
            mode = "camera image under the overlay"
        }
        let reading = save(final, as: name)
        let cameraBrightness = Self.mean(Self.grid(of: final))
        let isLive = (reading.map { $0.spread > 0.02 } ?? false) && manager.isCameraLive
        check(isLive, "shot \(name)", shotFacts(name, reading, window)
            + " made=\(mode) cameraViews=\(cameraViews.count) windowVsOverlay=\(String(format: "%.3f", difference)) cameraLive=\(manager.isCameraLive) brightness=\(String(format: "%.3f", cameraBrightness)) overlayFile=\(overlayReading == nil ? "none" : name + "-overlay.png")")
    }

    /// The camera image as the screen shows it, with the overlay drawn over it where it isn't dark.
    /// The dark boxes behind words go, so this is for seeing the two together, and `-overlay` for the layout.
    private func compose(overlay: UIImage, in window: UIWindow) -> UIImage? {
        guard let frame = manager.currentFrameWhileRunning, let orientation = window.windowScene?.interfaceOrientation else { return nil }
        let pointSize = window.bounds.size
        let scale = window.traitCollection.displayScale
        let buffer = frame.capturedImage
        let imageSize = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        // Image points 0 to 1 to view points 0 to 1 (both from the top left), as the app's own picture does it.
        let display = frame.displayTransform(for: orientation, viewportSize: pointSize)
        let toNormal = CGAffineTransform(scaleX: 1 / imageSize.width, y: 1 / imageSize.height)
        let flipImage = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -1)
        let toPixels = CGAffineTransform(scaleX: pointSize.width * scale, y: pointSize.height * scale)
        let flipView = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -1)
        let transform = toNormal.concatenating(flipImage).concatenating(display).concatenating(flipView).concatenating(toPixels)
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: transform)
        let bounds = CGRect(x: 0, y: 0, width: pointSize.width * scale, height: pointSize.height * scale)
        guard let camera = CIContext().createCGImage(image, from: bounds) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: pointSize, format: format).image { _ in
            UIImage(cgImage: camera, scale: scale, orientation: .up).draw(in: CGRect(origin: .zero, size: pointSize))
            overlay.draw(in: CGRect(origin: .zero, size: pointSize), blendMode: .lighten, alpha: 1)
        }
    }

    private func save(_ image: UIImage, as name: String) -> (spread: Double, width: Int, height: Int)? {
        let url = Self.shotsFolder.appendingPathComponent(name + ".png")
        guard let data = image.pngData() else { return nil }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            fail("shot \(name)", "not written: \(String(describing: error))")
            return nil
        }
        let grid = Self.grid(of: image)
        let average = Self.mean(grid)
        let spread = grid.map { abs($0 - average) }.max() ?? 0
        return (spread, Int(image.size.width * image.scale), Int(image.size.height * image.scale))
    }

    private func shotFacts(_ name: String, _ reading: (spread: Double, width: Int, height: Int)?, _ window: UIWindow) -> String {
        "file=Documents/ipad-drive-shots/\(name).png pixels=\(reading?.width ?? 0)x\(reading?.height ?? 0) points=\(Int(window.bounds.width))x\(Int(window.bounds.height)) spread=\(String(format: "%.4f", reading?.spread ?? 0))"
    }

    private static func views(in view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap(views(in:))
    }

    /// A coarse grid of brightness, 0 to 1.
    private static func grid(of image: UIImage) -> [Double] {
        guard let cgImage = image.cgImage else { return [] }
        let columns = 64
        let rows = 48
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            return true
        }
        guard drawn else { return [] }
        var grid: [Double] = []
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let sum = Int(pixels[index]) + Int(pixels[index + 1]) + Int(pixels[index + 2])
            grid.append(Double(sum) / 765)
        }
        return grid
    }

    private static func mean(_ grid: [Double]) -> Double {
        grid.isEmpty ? 0 : grid.reduce(0, +) / Double(grid.count)
    }

    /// The list of the fresh air page is longer than the screen, and only a person scrolls it.
    private func scrollToTheEnd() {
        guard let window = keyWindow else { return }
        let scrolls = Self.views(in: window).compactMap { $0 as? UIScrollView }.filter { $0.contentSize.height > $0.bounds.height && $0.bounds.height > 300 }
        guard let scroll = scrolls.first else { return }
        let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: max(end, 0)), animated: false)
    }

    // MARK: What's seeded

    /// An hour of made-up readings of a finished session with its fresh air worked out.
    private func seedReading(roomID: UUID, directory: URL) throws -> CO2Session {
        let sensorID = "Aranet4 \(IPadDriveSensorPick.ownersSensor)"
        let stop = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)).addingTimeInterval(-300)
        let start = stop.addingTimeInterval(-3600)
        var session = CO2Session(roomID: roomID, sensorID: sensorID, purpose: .spotReading, startedAt: start, placement: .notPlaced(heightMeters: 1.1), notes: "Made up for the shot", sensorIntervalSeconds: 60)
        session.stoppedAt = stop
        let readings = (0..<60).map { minute -> CO2Reading in
            let time = session.startedAt.addingTimeInterval(Double(minute) * 60)
            let rise = 700 * (1 - exp(-Double(minute) / 25))
            var reading = CO2Reading(time: time, co2PPM: 600 + Int(rise) + (minute % 3), temperatureCelsius: 21.4 + Double(minute % 4) * 0.1, humidityPercent: 40 + Double(minute % 5) * 0.2, pressureHPa: 1010 + Double(minute % 3) * 0.1, sensorID: sensorID, source: .history)
            reading.session = .session(session.id)
            return reading
        }
        _ = try CO2ReadingsFile.append(readings, to: directory)
        let stopTime = session.stoppedAt ?? stop
        let minutes = CO2SessionRules.minutes(start: session.startedAt, stop: stopTime, sensorID: sensorID, readings: readings)
        session.logReadAt = stop.addingTimeInterval(60)
        session.quality = CO2SessionQuality(minutes)
        let estimate = """
        {"volumeCubicMeters":40,"airChangesPerHour":[1.2],"litersPerSecond":[13.3],"exhalationRate":0.55,"rootMeanSquarePPM":18,
        "readingsUsed":55,"fitsTheReadings":true,"infectionRiskPercent":2.4,"exposedPeople":1,"modelVersion":"\(CO2AirRules.modelVersion)"}
        """
        session.air = CO2SessionAir(
            peopleChanges: [.init(at: session.startedAt, people: 2)],
            airChangedAt: [],
            airCleanerRunning: false,
            estimate: try JSONDecoder().decode(CO2SessionAir.Estimate.self, from: Data(estimate.utf8))
        )
        try CO2SessionsFile.save([session], to: directory)
        return session
    }

    /// Plain made-up pictures for Check pictures, one with a sign the real text check can read.
    private func seedPictures(directory: URL) throws {
        let photos = directory.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        let seeds: [(String, UIColor, String?)] = [("wall", .systemGray4, nil), ("sign", .white, "ROOM SAMPLE SIGN"), ("floor", .brown, nil), ("door", .systemTeal, nil)]
        for (name, color, sign) in seeds {
            let size = CGSize(width: 960, height: 720)
            let data = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.9) { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                guard let sign else { return }
                NSAttributedString(string: sign, attributes: [.font: UIFont.boldSystemFont(ofSize: 72), .foregroundColor: UIColor.black]).draw(at: CGPoint(x: 80, y: 320))
            }
            try data.write(to: photos.appendingPathComponent(name + ".jpg"))
        }
    }
}
#endif
