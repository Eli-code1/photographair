import Foundation
import IndoorAirMapperCore
import simd

/// Task 131 (B1 of ar-testing-plan.md, section 5): the test walk on the CO2 sensor's camera screen of a dev copy. With
/// the switch in Settings > Diagnostics on, the screen shows one small step line, Mark Corner and the two questions
/// (`TestWalkCard`); the rules are the package's `TestWalk`. When the screen closes, one `test walk:` line goes to the
/// recorder for the scorer. With the switch off, or in a TestFlight or App Store build, `testWalk` stays nil and
/// nothing here runs.
extension AnnotateModel {
    /// The visits of each build to each room, so the line says visit 1 or 2.
    static let testWalkVisitsKey = "diagnostics.testWalkVisits"

    /// Which copy of the app the line comes from, as the visit score line says it (until task 127's review gives it
    /// one name): a Debug build is a dev copy.
    static var testWalkCopy: String {
        #if DEBUG
        return "dev"
        #else
        return "release"
        #endif
    }

    /// The switch, read once when the placing of the CO2 sensor starts. Dev copies only.
    static var testWalkIsOn: Bool {
        #if DEBUG
        return UserDefaults.standard.object(forKey: TestWalkText.storageKey) as? Bool ?? TestWalkText.isOnByDefault
        #else
        return false
        #endif
    }

    func startTheTestWalkIfOn() {
        guard mode == .placingCO2Sensor, testWalkState == nil, Self.testWalkIsOn else { return }
        setTestWalk(TestWalk())
        AppLog.record("sensor", "test walk started room=\(roomID.uuidString)")
    }

    /// Every look of the guide while placing is open (`updateCO2Guide`).
    func lookTheTestWalk(camera: SIMD3<Float>, now: TimeInterval) {
        guard var walk = testWalkState else { return }
        let before = walk.step
        walk.look(placingIsOpen: true, spotMeters: co2Guide?.target == nil ? nil : co2Guide?.distanceMeters, camera: camera, now: now)
        if walk.step != before { AppLog.record("sensor", "test walk step \(before.rawValue) to \(walk.step.rawValue)") }
        setTestWalk(walk)
    }

    /// Mark Corner: the middle of the screen, through the same raycaster as Place Here; nothing is stored in the room.
    func markTestWalkCorner() {
        guard var walk = testWalkState, walk.showsMarkCorner, canPlace else { return }
        switch raycastForTheTestWalk() {
        case .success(let hit):
            guard walk.markCorner(hit.position) else { return }
            let p = hit.position
            AppLog.record("sensor", "test walk corner \(walk.corners.count) at " + String(format: "(%.3f,%.3f,%.3f)", locale: Locale(identifier: "en_US_POSIX"), p.x, p.y, p.z))
            PlacementFeel.shared.light()
            setTestWalk(walk)
        case .failure(let error):
            AppLog.record("sensor", "test walk corner missed: \(error)")
        }
    }

    func answerTestWalk(_ answer: TestWalkGreenAnswer) {
        guard var walk = testWalkState else { return }
        walk.answer(answer)
        setTestWalk(walk)
    }

    func answerTestWalk(_ answer: TestWalkSensorAnswer) {
        guard var walk = testWalkState else { return }
        walk.answer(answer)
        setTestWalk(walk)
    }

    /// At close: the answers and the corners in one line, once.
    func recordTheTestWalk(build: Int?, copy: String?) {
        guard let walk = testWalkState else { return }
        testWalkState = nil
        var visits = (UserDefaults.standard.data(forKey: Self.testWalkVisitsKey)).flatMap { try? JSONDecoder().decode(TestWalkVisits.self, from: $0) }
            ?? TestWalkVisits()
        let visit = visits.next(build: build, roomID: roomID)
        if let data = try? JSONEncoder().encode(visits) { UserDefaults.standard.set(data, forKey: Self.testWalkVisitsKey) }
        let box = co2Guide?.target?.objectID.flatMap { id in roomGeometry?.objects.first { $0.id == id } }
        AppLog.record("sensor", walk.recordLine(build: build, copy: copy, roomID: roomID, visit: visit, box: box))
    }

    /// The full state goes in `testWalkState` at every look; the screen's copy only when something it shows changed,
    /// so the looks don't redraw the screen.
    private func setTestWalk(_ walk: TestWalk) {
        testWalkState = walk
        let shown = testWalk
        if shown?.step != walk.step || shown?.corners.count != walk.corners.count || shown?.green != walk.green || shown?.sensor != walk.sensor {
            testWalk = walk
        }
    }
}
