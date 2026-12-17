#if DEBUG
import simd
import XCTest
@testable import IndoorAirMapperCore

/// The pure parts of the iPad's self-driving mode (debug builds only).
final class IPadDriveRulesTests: XCTestCase {
    // MARK: The scenario

    func testTheScenarioComesFromTheLaunchArgument() {
        XCTAssertEqual(IPadDriveScenario.requested(in: ["app", "-ipadDrive", "aranet"]), .aranet)
        XCTAssertEqual(IPadDriveScenario.requested(in: ["app", "-ipadDrive", "screens", "-other"]), .screens)
    }

    func testTheWalkIsAScenarioOfItsOwn() {
        XCTAssertEqual(IPadDriveScenario.requested(in: ["app", "-ipadDrive", "arwalk"]), .arwalk)
        XCTAssertEqual(IPadDriveScenario.arwalk.logFileName, "ipad-drive-arwalk.log")
    }

    func testTheWalkGoesOnUntilTheMapIsMappedOrItsTimeIsUp() {
        XCTAssertFalse(IPadDriveWalk.mapIsReady(status: .limited, elapsedSeconds: 10))
        XCTAssertFalse(IPadDriveWalk.mapIsReady(status: .extending, elapsedSeconds: 10), "more walking can still make it mapped")
        XCTAssertTrue(IPadDriveWalk.mapIsReady(status: .mapped, elapsedSeconds: 10))
        XCTAssertTrue(IPadDriveWalk.mapIsReady(status: .limited, elapsedSeconds: IPadDriveWalk.longestWalkSeconds))
        XCTAssertTrue(IPadDriveWalk.mapIsReady(status: .extending, elapsedSeconds: IPadDriveWalk.longestWalkSeconds))
    }

    func testTheScreenLinesAreCalmAndDifferent() {
        XCTAssertNotEqual(IPadDriveScreenLine.running, IPadDriveScreenLine.finished)
        let lines = [IPadDriveScreenLine.running, IPadDriveScreenLine.finished, IPadDriveWalk.walkLine, IPadDriveWalk.placeLine, IPadDriveWalk.turnAwayLine, IPadDriveWalk.comeBackLine]
        for line in lines {
            for word in ["tracking", "frame", "coordinate", "relocaliz", "features", "\u{2014}", "!"] {
                XCTAssertFalse(line.lowercased().contains(word), line)
            }
        }
    }

    func testAMissingOrUnknownScenarioIsNoDrive() {
        XCTAssertNil(IPadDriveScenario.requested(in: ["app"]))
        XCTAssertNil(IPadDriveScenario.requested(in: ["app", "-ipadDrive"]))
        XCTAssertNil(IPadDriveScenario.requested(in: ["app", "-ipadDrive", "walk"]))
    }

    func testEachScenarioHasItsOwnResultsFile() {
        XCTAssertEqual(IPadDriveScenario.ar.logFileName, "ipad-drive-ar.log")
        XCTAssertEqual(Set(IPadDriveScenario.allCases.map(\.logFileName)).count, IPadDriveScenario.allCases.count)
    }

    // MARK: The results file

    func testALineIsOneLineWithItsStatusAndFacts() {
        XCTAssertEqual(IPadDriveLog.line(.pass, check: "sensor found", facts: "ppm=500\ninterval=60"), "PASS sensor found: ppm=500 interval=60")
        XCTAssertEqual(IPadDriveLog.line(.fail, check: "log read", facts: ""), "FAIL log read")
        XCTAssertEqual(IPadDriveLog.line(.note, check: "plain", facts: "a\r\nb"), "NOTE plain: a b")
    }

    func testAskingTheOwnerAndTheEndHaveExactWords() {
        XCTAssertEqual(IPadDriveLog.needsOwner("Bluetooth"), "NEEDS OWNER: Bluetooth")
        XCTAssertEqual(IPadDriveLog.finished, "DRIVE FINISHED")
    }

    func testNoLineHasAnEmDash() {
        XCTAssertFalse(IPadDriveLog.line(.pass, check: "a\u{2014}b", facts: "c\u{2014}d").contains("\u{2014}"))
        XCTAssertFalse(IPadDriveLog.needsOwner("a\u{2014}b").contains("\u{2014}"))
    }

    // MARK: The sensor

    func testOnlyTheNamedSensorIsPicked() {
        let arguments = ["-ipadDrive", "aranet", IPadDriveSensorPick.launchArgument, "0ABCD"]
        XCTAssertEqual(IPadDriveSensorPick.ending(in: arguments), "0ABCD")
        XCTAssertEqual(IPadDriveSensorPick.pick(among: ["Aranet4 11111", "Aranet4 0ABCD"], ending: "0ABCD"), "Aranet4 0ABCD")
        XCTAssertNil(IPadDriveSensorPick.pick(among: ["Aranet4 11111"], ending: "0ABCD"))
        XCTAssertNil(IPadDriveSensorPick.pick(among: [], ending: "0ABCD"))
    }

    /// The drive writes to a sensor, so without a named one it never picks any (the serial lives on the Mac
    /// that runs the drive, never in the repository).
    func testNoSensorIsPickedWithoutANamedOne() {
        XCTAssertNil(IPadDriveSensorPick.ending(in: ["-ipadDrive", "aranet"]))
        XCTAssertNil(IPadDriveSensorPick.ending(in: ["-ipadDrive", "aranet", IPadDriveSensorPick.launchArgument]))
        XCTAssertNil(IPadDriveSensorPick.ending(in: ["-ipadDrive", "aranet", IPadDriveSensorPick.launchArgument, "  "]))
        XCTAssertNil(IPadDriveSensorPick.pick(among: ["Aranet4 11111"], ending: nil))
    }

    // MARK: The window of log minutes

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func log(_ values: [Int], sensor: String = "Aranet4 0ABCD") -> [CO2Reading] {
        values.enumerated().map { index, ppm in
            CO2Reading(time: start.addingTimeInterval(Double(index) * 60), co2PPM: ppm, temperatureCelsius: 21, humidityPercent: 40, pressureHPa: 1000, sensorID: sensor, source: .history)
        }
    }

    func testTheNewestWindowIncludesTheNewestReading() throws {
        let readings = log(Array(repeating: 500, count: 200))
        let window = try XCTUnwrap(IPadDriveLogWindow.newest(in: readings, minutes: 60))
        let last = try XCTUnwrap(readings.last?.time)
        XCTAssertGreaterThan(window.end, last)
        XCTAssertLessThanOrEqual(window.end.timeIntervalSince(last), 1)
        XCTAssertEqual(window.duration, 3600, accuracy: 0.001)
    }

    func testAShortLogGivesAllOfItsMinutes() throws {
        let readings = log(Array(repeating: 500, count: 10))
        let window = try XCTUnwrap(IPadDriveLogWindow.newest(in: readings, minutes: 60))
        let first = try XCTUnwrap(readings.first?.time)
        XCTAssertLessThanOrEqual(window.start, first)
        XCTAssertLessThan(window.duration, 3600)
        XCTAssertNil(IPadDriveLogWindow.newest(in: [], minutes: 60))
    }

    func testTheWindowWithMostChangeFindsTheRise() throws {
        // Flat, a rise of 300 ppm, flat: the window must hold the rise.
        let values = Array(repeating: 500, count: 300) + (0..<60).map { 500 + $0 * 5 } + Array(repeating: 800, count: 300)
        let readings = log(values)
        let window = try XCTUnwrap(IPadDriveLogWindow.mostChange(in: readings, minutes: 120))
        let inside = readings.filter { $0.time >= window.start && $0.time < window.end }.compactMap(\.co2PPM)
        XCTAssertGreaterThanOrEqual((inside.max() ?? 0) - (inside.min() ?? 0), 250)
        XCTAssertEqual(window.duration, 7200, accuracy: 0.001)
    }

    func testTheWindowWithMostChangeOfAnEmptyLogIsNil() {
        XCTAssertNil(IPadDriveLogWindow.mostChange(in: [], minutes: 120))
    }

    // MARK: Task b85: every window of the last day

    func testEveryWindowOfTheLastDayStepsBackFromTheNewestReading() throws {
        // Two days of minutes.
        let readings = log(Array(repeating: 500, count: 48 * 60))
        let windows = IPadDriveLogWindow.every(in: readings, minutes: 120, stepMinutes: 60, withinHours: 24)
        let last = try XCTUnwrap(readings.last?.time)
        // 2 hour windows, one an hour, all inside the last 24 hours: 23 of them, oldest first.
        XCTAssertEqual(windows.count, 23)
        XCTAssertTrue(windows.allSatisfy { abs($0.duration - 7200) < 0.001 })
        let newest = try XCTUnwrap(windows.last)
        XCTAssertGreaterThan(newest.end, last)
        XCTAssertLessThanOrEqual(newest.end.timeIntervalSince(last), 1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(windows.first).start, newest.end.addingTimeInterval(-24 * 3600))
        XCTAssertEqual(zip(windows, windows.dropFirst()).map { $1.start.timeIntervalSince($0.start) }, Array(repeating: 3600, count: 22))
    }

    func testEveryWindowOfAShortLogStaysInsideIt() throws {
        let readings = log(Array(repeating: 500, count: 200))
        let windows = IPadDriveLogWindow.every(in: readings, minutes: 120, stepMinutes: 60, withinHours: 24)
        let first = try XCTUnwrap(readings.first?.time)
        XCTAssertEqual(windows.count, 2)
        XCTAssertTrue(windows.allSatisfy { $0.start >= first })
        XCTAssertTrue(IPadDriveLogWindow.every(in: [], minutes: 120, stepMinutes: 60, withinHours: 24).isEmpty)
    }

    func testAWindowsOutcomeSaysWhatThePageWouldSayAndWhatEachAnswerGives() throws {
        // Flat for 20 minutes, a rise of 400 ppm over an hour with one person, then everyone leaves and it falls.
        var values = Array(repeating: 520, count: 20)
        values += (0..<60).map { 520 + Int(400 * (1 - exp(-Double($0) / 30))) }
        let top = values.last ?? 0
        values += (0..<60).map { 440 + Int(Double(top - 440) * exp(-Double($0) / 25)) }
        let readings = log(values)
        let window = DateInterval(start: start, end: start.addingTimeInterval(Double(values.count) * 60))
        let outcome = IPadDriveWindowSweep.outcome(of: window, log: readings, volumeCubicMeters: 40, people: 1)
        XCTAssertNil(outcome.whyNot)
        XCTAssertGreaterThan(outcome.swingPPM, 300)
        XCTAssertNotNil(outcome.fall)
        XCTAssertEqual(outcome.tries.map(\.answer), ["one person throughout", "everyone left at the fall", "air changed at the fall"])
        XCTAssertTrue(outcome.line.contains("whyNot=none"), outcome.line)
        XCTAssertTrue(outcome.line.contains("everyone left at the fall"), outcome.line)

        // A flat hour: the page's own reason, and nothing is tried.
        // A wobble, as a real sensor has: a reading that never changes is flagged as stuck.
        let flat = log((0..<60).map { 600 + ($0 % 4) * 3 })
        let still = IPadDriveWindowSweep.outcome(of: DateInterval(start: start, duration: 3600), log: flat, volumeCubicMeters: 40, people: 1)
        XCTAssertEqual(still.whyNot, .tooLittleChange)
        XCTAssertTrue(still.tries.isEmpty)
        XCTAssertTrue(still.line.contains("whyNot=tooLittleChange"), still.line)
    }

    // MARK: A room made of what the camera sees

    private func wall(center: SIMD3<Float>, normal: SIMD3<Float>, width: Float, height: Float) -> IPadDriveSeenPlane {
        let side = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), normal))
        let up = SIMD3<Float>(0, 1, 0)
        let corners = [
            center - side * width / 2 - up * height / 2, center + side * width / 2 - up * height / 2,
            center + side * width / 2 + up * height / 2, center - side * width / 2 + up * height / 2,
        ]
        return IPadDriveSeenPlane(center: center, normal: normal, corners: corners)
    }

    private func level(y: Float, x: Float = 0, width: Float = 2, depth: Float = 3) -> IPadDriveSeenPlane {
        let center = SIMD3<Float>(x, y, 0)
        let corners = [
            center + SIMD3(-width / 2, 0, -depth / 2), center + SIMD3(width / 2, 0, -depth / 2),
            center + SIMD3(width / 2, 0, depth / 2), center + SIMD3(-width / 2, 0, depth / 2),
        ]
        return IPadDriveSeenPlane(center: center, normal: SIMD3(0, 1, 0), corners: corners)
    }

    func testNothingSeenMakesNoRoom() {
        XCTAssertNil(IPadDriveSeenRoom.geometry(from: [], at: start))
        // Slanted: neither a wall nor a floor.
        let slanted = IPadDriveSeenPlane(center: .zero, normal: simd_normalize(SIMD3<Float>(1, 1, 0)), corners: [])
        XCTAssertNil(IPadDriveSeenRoom.geometry(from: [slanted], at: start))
    }

    func testUprightPlanesBecomeWallsTheirSizeAndNormalKept() throws {
        let plane = wall(center: SIMD3(1, 1, -2), normal: SIMD3(0, 0, 1), width: 3, height: 2.5)
        let geometry = try XCTUnwrap(IPadDriveSeenRoom.geometry(from: [plane], at: start))
        XCTAssertEqual(geometry.source, .fixture)
        let surface = try XCTUnwrap(geometry.surfaces.first)
        XCTAssertEqual(surface.kind, .wall)
        XCTAssertEqual(surface.dimensions.x, 3, accuracy: 0.001)
        XCTAssertEqual(surface.dimensions.y, 2.5, accuracy: 0.001)
        XCTAssertEqual(simd_dot(surface.worldNormal, SIMD3(0, 0, 1)), 1, accuracy: 0.001)
        XCTAssertEqual(surface.transform.position.z, -2, accuracy: 0.001)
    }

    func testTheLowestLevelPlaneIsTheOnlyFloor() throws {
        let geometry = try XCTUnwrap(IPadDriveSeenRoom.geometry(from: [level(y: 0.7), level(y: -0.4, x: 1), level(y: 2.4)], at: start))
        let floors = geometry.surfaces.filter { $0.kind == .floor }
        XCTAssertEqual(floors.count, 1)
        XCTAssertEqual(floors[0].transform.position.y, -0.4, accuracy: 0.001)
        XCTAssertEqual(floors[0].dimensions.x, 2, accuracy: 0.001)
        XCTAssertEqual(floors[0].dimensions.y, 3, accuracy: 0.001)
    }

    func testThePositionCheckAcceptsSuchARoomAsAModel() throws {
        let walls = [wall(center: SIMD3(0, 1, -2), normal: SIMD3(0, 0, 1), width: 4, height: 2.5), wall(center: SIMD3(-2, 1, 0), normal: SIMD3(1, 0, 0), width: 4, height: 2.5)]
        let geometry = try XCTUnwrap(IPadDriveSeenRoom.geometry(from: walls + [level(y: 0)], at: start))
        let result = ScanAlignmentCheck.evaluate(samples: [], geometry: geometry, rule: .ofToday)
        // No samples: nothing can be said, and the model itself is not what stops it.
        XCTAssertEqual(result.verdict, .insufficientData)
    }

    // Build 80: the walk shows the camera and says how far the map has come, from the best status
    // reached so far, so the line doesn't flicker as ARKit goes back and forth.
    func testTheWalkSaysHowFarTheMapHasCome() {
        XCTAssertEqual(IPadDriveWalk.progressLine(best: .notAvailable, secondsLeft: 118.4), "The map is just starting. Up to 119 more seconds.")
        XCTAssertEqual(IPadDriveWalk.progressLine(best: .limited, secondsLeft: 60), "The map is just starting. Up to 60 more seconds.")
        XCTAssertEqual(IPadDriveWalk.progressLine(best: .extending, secondsLeft: 30.2), "The map is filling in. Up to 31 more seconds.")
        XCTAssertEqual(IPadDriveWalk.progressLine(best: .mapped, secondsLeft: 12), "The map is done.")
        XCTAssertEqual(IPadDriveWalk.progressLine(best: .extending, secondsLeft: -3), "The map is filling in. Up to 0 more seconds.")
    }

    // MARK: Task b95: the made-up things of the placing shot, where the camera looks

    func testALevelPlaneJustUnderTheCameraIsATopAndTheFloorIsATableHeightBelowIt() {
        // The drive of 2026-11-08: the iPad on the floor looked down at a dresser top 0.145 m below it.
        let dresser = IPadDriveSpotsRoom.floor(lowestLevelY: -0.145, cameraY: 0)
        XCTAssertEqual(dresser.source, .belowATop)
        XCTAssertEqual(dresser.y, -0.145 - 0.75, accuracy: 0.0001)
        // At 0.5 m or more below the camera, the lowest plane is the floor.
        let floor = IPadDriveSpotsRoom.floor(lowestLevelY: -1.2, cameraY: 0.1)
        XCTAssertEqual(floor.source, .lowestPlane)
        XCTAssertEqual(floor.y, -1.2, accuracy: 0.0001)
        XCTAssertEqual(IPadDriveSpotsRoom.floor(lowestLevelY: -0.5, cameraY: 0).source, .lowestPlane)
        XCTAssertEqual(IPadDriveSpotsRoom.floor(lowestLevelY: -0.49, cameraY: 0).source, .belowATop)
        // No level plane, or only one above the camera: the guess of before, 1.3 m under the camera.
        for lowest in [nil, Float(0.4)] {
            let guessed = IPadDriveSpotsRoom.floor(lowestLevelY: lowest, cameraY: 0.2)
            XCTAssertEqual(guessed.source, .guessed)
            XCTAssertEqual(guessed.y, 0.2 - 1.3, accuracy: 0.0001)
        }
    }

    func testTheLevelWayAheadIsWhereTheCameraFacesAndItsUpWhenItLooksStraightDown() throws {
        let tilted = try XCTUnwrap(IPadDriveSpotsRoom.ahead(forward: simd_normalize(SIMD3<Float>(0, -1, -1)), up: simd_normalize(SIMD3<Float>(0, 1, -1))))
        XCTAssertEqual(simd_distance(tilted, SIMD3(0, 0, -1)), 0, accuracy: 0.0001)
        let down = try XCTUnwrap(IPadDriveSpotsRoom.ahead(forward: SIMD3(0, -1, 0), up: SIMD3(1, 0, 0)))
        XCTAssertEqual(simd_distance(down, SIMD3(1, 0, 0)), 0, accuracy: 0.0001)
        XCTAssertNil(IPadDriveSpotsRoom.ahead(forward: SIMD3(0, -1, 0), up: SIMD3(0, 1, 0)))
    }

    func testTheAimIsOnATopOnlyWhenTheMiddleOfTheScreenHitsOneATableHeightUp() {
        let camera = SIMD3<Float>(0, 0, 0)
        let forward = simd_normalize(SIMD3<Float>(0, -0.3, -1))
        let ahead = SIMD3<Float>(0, 0, -1)
        // The dresser top, with the floor a table height under it.
        let onTop = IPadDriveSpotsRoom.aim(hit: SIMD3(0, -0.145, -0.5), cameraPosition: camera, forward: forward, ahead: ahead, floorY: -0.895)
        XCTAssertTrue(onTop.isOnATop)
        XCTAssertEqual(simd_distance(onTop.point, SIMD3(0, -0.145, -0.5)), 0, accuracy: 0.0001)
        // The floor itself is no top: the made-up top is where the ray crosses a table height, in view.
        let onFloor = IPadDriveSpotsRoom.aim(hit: SIMD3(0, -1.3, -4.33), cameraPosition: camera, forward: forward, ahead: ahead, floorY: -1.3)
        XCTAssertFalse(onFloor.isOnATop)
        XCTAssertEqual(onFloor.point.y, -0.55, accuracy: 0.0001)
        XCTAssertEqual(onFloor.point.z, -0.55 / 0.3, accuracy: 0.001)
        // A top higher than 1.5 m is seen from below: no top either.
        XCTAssertFalse(IPadDriveSpotsRoom.aim(hit: SIMD3(0, 0.3, -1), cameraPosition: camera, forward: forward, ahead: ahead, floorY: -1.3).isOnATop)
        // Nothing hit, the camera looking level: a metre ahead at a table height.
        let level = IPadDriveSpotsRoom.aim(hit: nil, cameraPosition: camera, forward: ahead, ahead: ahead, floorY: -1.3)
        XCTAssertFalse(level.isOnATop)
        XCTAssertEqual(simd_distance(level.point, SIMD3(0, -0.55, -1)), 0, accuracy: 0.0001)
        // Then the log says how to point the iPad, plainly.
        XCTAssertEqual(IPadDriveSpotsRoom.pointTheIPadLine, "Point the iPad at a table or desk top about a metre away, from a little above.")
    }

    func testTheMadeUpDeskLiesUnderTheAimAndAllOfItsTopIsGreen() throws {
        // The drive of 2026-11-08, in the drive's own steps: a dresser top 0.145 m under the camera, half a metre ahead.
        let camera = SIMD3<Float>(0.2, 0, 0.1)
        let ahead = simd_normalize(SIMD3<Float>(1, 0, -2))
        let floor = IPadDriveSpotsRoom.floor(lowestLevelY: -0.145, cameraY: camera.y)
        let hit = camera + ahead * 0.5 + SIMD3(0, -0.145, 0)
        let aim = IPadDriveSpotsRoom.aim(hit: hit, cameraPosition: camera, forward: simd_normalize(hit - camera), ahead: ahead, floorY: floor.y)
        XCTAssertTrue(aim.isOnATop)
        let layout = try IPadDriveSpotsRoom.layout(aim: aim.point, ahead: ahead, floorY: floor.y)

        // The desk: 1.2 by 0.6 m, standing on the floor, its top at the aimed top, centred under the aim.
        XCTAssertEqual(layout.desk.category, "table")
        XCTAssertEqual(layout.desk.dimensions.x, 1.2, accuracy: 0.0001)
        XCTAssertEqual(layout.desk.dimensions.z, 0.6, accuracy: 0.0001)
        XCTAssertEqual(layout.desk.transform.position.y - layout.desk.dimensions.y / 2, floor.y, accuracy: 0.0001)
        XCTAssertEqual(layout.desk.transform.position.y + layout.desk.dimensions.y / 2, hit.y, accuracy: 0.0001)
        XCTAssertEqual(layout.desk.transform.position.x, hit.x, accuracy: 0.0001)
        XCTAssertEqual(layout.desk.transform.position.z, hit.z, accuracy: 0.0001)
        // Its long side runs across the view.
        let along = layout.desk.transform.simdMatrix.columns.0
        XCTAssertEqual(simd_dot(SIMD3(along.x, along.y, along.z), ahead), 0, accuracy: 0.0001)

        // The chair and the supply more than 1.5 m from the desk's edge.
        let deskSize = layout.desk.dimensions.simd
        let chairGap = (0..<8).map { corner -> Double in
            let local = SIMD3<Float>(corner & 1 == 0 ? -0.5 : 0.5, corner & 2 == 0 ? -0.5 : 0.5, corner & 4 == 0 ? -0.5 : 0.5) * deskSize
            let world = layout.desk.transform.simdMatrix * SIMD4(local, 1)
            return MonitorPlacementCheck.distance(from: SIMD3(world.x, world.y, world.z), toBox: layout.chair.transform, size: layout.chair.dimensions.simd)
        }.min() ?? 0
        XCTAssertGreaterThan(chairGap, 1.5)
        let supplyGap = MonitorPlacementCheck.distance(from: layout.supply, toBox: layout.desk.transform, size: deskSize)
        XCTAssertGreaterThan(supplyGap, 1.5)

        // The room as the drive saves it: its floor moved down, the desk, the chair, the supply.
        let seen = try XCTUnwrap(IPadDriveSeenRoom.geometry(from: [level(y: -0.145, x: hit.x, width: 0.8, depth: 0.5)], at: start))
        var geometry = IPadDriveSpotsRoom.settingTheFloor(of: seen, to: floor.y, around: camera)
        XCTAssertEqual(try XCTUnwrap(geometry.floorY), floor.y, accuracy: 0.0001)
        geometry.objects = [layout.chair, layout.desk]
        let vent = HVACAnnotation(type: .supply, transform: try SpatialTransform(translation: layout.supply), widthMeters: 0.4, heightMeters: 0.2,
                                  detectionMethod: .manual, userConfirmed: true, createdAt: start, updatedAt: start,
                                  provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .manual, estimated: true))
        let zones = MonitorPlacementZones(geometry: geometry, vents: [vent])
        let best = try XCTUnwrap(zones.spots.best)
        XCTAssertEqual(best.objectID, layout.desk.id)
        XCTAssertEqual(best.areaSquareMeters, 1.1 * 0.5, accuracy: 0.001, "all of the top passes, 5 cm in from its edge (task 116)")
        XCTAssertNil(zones.spots.fallback)
        XCTAssertTrue(best.rectangles.contains { $0.contains(hit) })
        XCTAssertEqual(zones.aim(at: hit)?.line, SensorSpotText.good)
    }

    func testSettingTheFloorMovesItKeepingItsSizeAndTheWallsOrAddsOne() throws {
        let walls = [wall(center: SIMD3(0, 1, -2), normal: SIMD3(0, 0, 1), width: 3, height: 2)]
        let seen = try XCTUnwrap(IPadDriveSeenRoom.geometry(from: walls + [level(y: -0.1)], at: start))
        let moved = IPadDriveSpotsRoom.settingTheFloor(of: seen, to: -0.85, around: .zero)
        XCTAssertEqual(moved.surfaces.filter { $0.kind == .wall }, seen.surfaces.filter { $0.kind == .wall })
        let floor = try XCTUnwrap(moved.surfaces.first { $0.kind == .floor })
        XCTAssertEqual(floor.transform.position.y, -0.85, accuracy: 0.0001)
        XCTAssertEqual(floor.dimensions, try XCTUnwrap(seen.surfaces.first { $0.kind == .floor }).dimensions)
        XCTAssertEqual(try XCTUnwrap(moved.floorY), -0.85, accuracy: 0.0001)

        // Only a wall seen: the check would take the wall's foot for the floor, so a floor is added under the camera.
        let wallOnly = try XCTUnwrap(IPadDriveSeenRoom.geometry(from: walls, at: start))
        let added = IPadDriveSpotsRoom.settingTheFloor(of: wallOnly, to: -1.3, around: SIMD3(0.5, 0, -1))
        XCTAssertEqual(try XCTUnwrap(added.floorY), -1.3, accuracy: 0.0001)
        let addedFloor = try XCTUnwrap(added.surfaces.first { $0.kind == .floor })
        XCTAssertEqual(addedFloor.transform.position.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(addedFloor.transform.position.z, -1, accuracy: 0.0001)
    }
}
#endif
