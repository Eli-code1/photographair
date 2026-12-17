import XCTest
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Faults the line review of 2026-12-16 found in the app's own models, each with a test that failed first.
@MainActor
final class AuditFixesTests: AppModelTestCase {
    /// A sensor scanner whose setup waits until the test lets it go, so a setup can be under way while a start runs.
    @MainActor private final class HeldSetupScanner: CO2SensorScanning {
        var access: CO2SensorAccess = .ready
        var sensorsInRange: [CO2SensorInRange] = []
        var onAdvertisement: ((CO2SensorInRange) -> Void)?
        var logProgress: CO2LogProgress?
        private var heldSetup: CheckedContinuation<AranetSetupOutcome, Never>?
        var setupIsHeld: Bool { heldSetup != nil }

        func startScanning(askingPermission: Bool) {}
        func stopScanning() {}

        func fetchHistory(of sensorID: String) async throws -> [CO2Reading] {
            let now = CO2Clock.now()
            return (0..<120).map { index in
                CO2Reading(time: now.addingTimeInterval(Double((index - 120) * 60)), co2PPM: 600, temperatureCelsius: 21,
                           humidityPercent: 45, pressureHPa: 1010, sensorID: sensorID, source: .history)
            }
        }

        func prepare(_ sensorID: String, keepLog: @MainActor ([CO2Reading]) async throws -> Void) async throws -> AranetSetupOutcome {
            await withCheckedContinuation { heldSetup = $0 }
        }

        func letTheSetupGo() {
            heldSetup?.resume(returning: AranetSetupOutcome(smartHomeOn: true, intervalSeconds: 60))
            heldSetup = nil
        }
    }

    private func sensor(_ name: String, sharesReadings: Bool) -> CO2SensorInRange {
        CO2SensorInRange(name: name, peripheralID: nil, reading: nil, sharesReadings: sharesReadings, seenAt: Date(), firmwareVersion: "1.3.5")
    }

    /// Stopping the sensor's reading in another room and starting here must start here, even while another sensor's
    /// setup holds the setup queue. Before the fix the list of running readings was refreshed only when setup ran, so
    /// the start still saw the reading it had just stopped and quietly refused.
    func testStartingHereAfterStoppingElsewhereStartsWhileAnotherSensorIsBeingSetUp() async throws {
        let environment = environment()
        let store = environment.projectStore
        let bundle = try await DemoClassroom.install(into: store)
        let elsewhere = try await roomFolder(bundle, in: environment)
        let sensorID = "Aranet4 AUD01"
        let started = Date(timeIntervalSince1970: (CO2Clock.now().timeIntervalSince1970 - 30 * 60).rounded(.down))
        var sessions = (try? CO2SessionsFile.load(from: elsewhere)) ?? []
        let other = CO2Session(roomID: bundle.room.id, sensorID: sensorID, purpose: .spotReading, startedAt: started,
                               placement: .notPlaced(heightMeters: 1.1), notes: "", sensorIntervalSeconds: 60)
        sessions.append(other)
        try CO2SessionsFile.save(sessions, to: elsewhere)

        let here = try await store.createRoom(projectID: bundle.project.id, name: "Room 2")
        let scanner = HeldSetupScanner()
        let model = RoomSensorModel(projectID: bundle.project.id, roomID: here.id, store: store, scanner: scanner,
                                    reminders: CO2NoReminders(), listens: false, onChange: {})
        await model.load()

        // Another sensor's setup is under way and holds the queue.
        let setup = Task { await model.prepare(sensor("Aranet4 AUD02", sharesReadings: false)) }
        for _ in 0..<100 where !scanner.setupIsHeld { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(scanner.setupIsHeld, "the other sensor's setup should be waiting")

        await model.stopElsewhereAndStart(sensor: sensor(sensorID, sharesReadings: true), placement: .notPlaced(heightMeters: 1.1), notes: "")

        let stoppedElsewhere = try XCTUnwrap(try CO2SessionsFile.load(from: elsewhere).first { $0.id == other.id })
        XCTAssertFalse(stoppedElsewhere.isRunning, "the reading in the other room stopped")
        XCTAssertNotNil(stoppedElsewhere.logReadAt, "and its log came in, so setup was asked for")
        XCTAssertEqual(model.running?.sensorID, sensorID, "the reading starts here")

        scanner.letTheSetupGo()
        await setup.value
    }

    /// Settings counts the pictures that wait in every project. A deleted project's pictures are gone, so they no
    /// longer count once Settings counts again.
    func testADeletedProjectsPicturesNoLongerCountInSettings() async throws {
        let environment = environment()
        let store = environment.projectStore
        let bundle = try await DemoClassroom.install(into: store)
        let folder = try await roomFolder(bundle, in: environment)
        let photos = folder.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data("a picture nobody has checked".utf8).write(to: photos.appendingPathComponent("audit-unchecked.jpg"))

        let waiting = PicturesWaiting(store: store, hashes: PictureHashCache())
        await waiting.refreshAll()
        XCTAssertGreaterThan(waiting.total(sendsToLab: true), 0, "the picture waits for its check")

        try await store.deleteProject(id: bundle.project.id)
        await waiting.refreshAll()
        XCTAssertEqual(waiting.total(sendsToLab: true), 0, "a deleted project's pictures no longer count")
    }

    /// A suggester that takes a moment and answers with the width it was asked about.
    private struct SlowWidthSuggester: VentTypeSuggesting {
        func suggest(for features: VentFeatureSummary) async -> VentTypeSuggestion {
            try? await Task.sleep(for: .milliseconds(400))
            return VentTypeSuggestion(suggestedType: .supply, likelihood: .likelyVent, confidence: .medium,
                                      reason: "width \(features.widthMeters ?? 0)", source: .appleIntelligence)
        }
    }

    /// The confirm sheet may ask again with new facts while the first ask still runs. The second ask gets the answer
    /// for its own facts, and that answer is the one kept. Before the fix the second ask joined the first and kept
    /// the first facts' answer under the new facts.
    func testAVentTypeAskWithNewFactsIsNotAnsweredWithTheOldFacts() async throws {
        let service = VentTypeSuggestionService(isEnabled: { true }, availability: { .available }, modelSuggester: SlowWidthSuggester())
        let candidateID = UUID()
        let narrow = VentFeatureSummary(surfaceContext: .ceiling, widthMeters: 0.2)
        let wide = VentFeatureSummary(surfaceContext: .ceiling, widthMeters: 0.6)

        async let first = service.suggestion(for: candidateID, features: narrow)
        try await Task.sleep(for: .milliseconds(100))
        let second = await service.suggestion(for: candidateID, features: wide)
        XCTAssertEqual(second?.reason, "width 0.6", "the second ask is answered for its own facts")
        let firstAnswer = await first
        XCTAssertEqual(firstAnswer?.reason, "width 0.2")

        let again = await service.suggestion(for: candidateID, features: wide)
        XCTAssertEqual(again?.reason, "width 0.6", "the answer kept for the wide facts is the wide one")
    }

    /// A marks file that exists but can't be read (damaged, or from a newer build) is never written over this launch,
    /// also when a new capture drops the marks of the scan before. Before the fix the drop wrote its shorter list over
    /// the file that a tap had left alone.
    func testANewCaptureLeavesAnUnreadableMarksFileAsItIs() async throws {
        let environment = environment()
        let store = environment.projectStore
        let bundle = try await DemoClassroom.install(into: store)
        let room = try await store.createRoom(projectID: bundle.project.id, name: "Marks")
        let damaged = Data("not a marks file".utf8)
        try await store.saveArtifact(damaged, kind: .scanMarks, projectID: bundle.project.id, roomID: room.id)

        let tappedAt = Date(timeIntervalSince1970: 1_800_000_000)
        await HVACScanMarkStore.set(UUID(), marked: true, store: store, projectID: bundle.project.id, roomID: room.id, at: tappedAt)
        await HVACScanMarkStore.dropMarks(madeBefore: tappedAt.addingTimeInterval(60), store: store, projectID: bundle.project.id, roomID: room.id)
        await HVACScanMarkStore.flush()
        defer { HVACScanMarkStore.forget(room.id) }

        let found = await store.artifactURL(.scanMarks, projectID: bundle.project.id, roomID: room.id)
        let url = try XCTUnwrap(found)
        XCTAssertEqual(try Data(contentsOf: url), damaged, "the marks file nobody could read is as it was")
    }

    /// After a scan is put back the room's marks file is the earlier scan's, readable again. Forgetting the room must
    /// forget that its old file couldn't be read, or every later tap stayed in memory only until the next launch.
    func testForgettingARoomAlsoForgetsThatItsMarksFileCouldNotBeRead() async throws {
        let environment = environment()
        let store = environment.projectStore
        let bundle = try await DemoClassroom.install(into: store)
        let room = try await store.createRoom(projectID: bundle.project.id, name: "Marks")
        try await store.saveArtifact(Data("not a marks file".utf8), kind: .scanMarks, projectID: bundle.project.id, roomID: room.id)
        defer { HVACScanMarkStore.forget(room.id) }
        _ = await HVACScanMarkStore.marks(store: store, projectID: bundle.project.id, roomID: room.id)

        try await HVACScanMarkFiles.write([], store: store, projectID: bundle.project.id, roomID: room.id)
        HVACScanMarkStore.forget(room.id)
        let tapped = UUID()
        await HVACScanMarkStore.set(tapped, marked: true, store: store, projectID: bundle.project.id, roomID: room.id,
                                    at: Date(timeIntervalSince1970: 1_800_000_000))
        await HVACScanMarkStore.flush()

        let saved = try await HVACScanMarkFiles.load(store: store, projectID: bundle.project.id, roomID: room.id)
        XCTAssertEqual(saved?.map(\.candidateID), [tapped], "the tap reached the readable file")
    }
}
