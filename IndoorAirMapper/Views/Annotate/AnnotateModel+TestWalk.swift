import Foundation
import IndoorAirMapperCore
import simd

/// Task 131 (B1 of the AR testing plan, section 5): the test walk on the CO2 sensor's camera screen of a dev copy. With
/// the switch in Settings > Diagnostics on, the screen shows one small step line, Mark Corner and the two questions
/// (`TestWalkCard`); the rules are the package's `TestWalk`. When the screen closes, one `test walk:` line goes to the
/// recorder for the scorer. With the switch off, or in a TestFlight or App Store build, `testWalk` stays nil and
/// nothing here runs.
extension AnnotateModel {
    /// The visits of each build to each room, so the line says visit 1 or 2.
    static let testWalkVisitsKey = "diagnostics.testWalkVisits"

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

    /// The box of the top the guide leads to now (nil for a spot on the floor, or none).
    private var testWalkBox: RoomObject? {
        co2Guide?.target?.objectID.flatMap { id in roomGeometry?.objects.first { $0.id == id } }
    }

    /// Every look of the guide while placing is open (`updateCO2Guide`). Review 1, I1: close by the guide's own stage,
    /// and clearly away only past `TestWalkConstants.awayMeters` from the edge of the spot's top.
    func lookTheTestWalk(camera: SIMD3<Float>, now: TimeInterval) {
        guard var walk = testWalkState else { return }
        let before = walk.step
        let isClose = co2Guide.map { $0.target == nil || $0.stage != .far } ?? false
        walk.look(placingIsOpen: true, isClose: isClose, awayMeters: testWalkBox.map { TestWalk.distanceToTop(from: camera, box: $0) },
                  camera: camera, now: now)
        if walk.step != before { AppLog.record("sensor", "test walk step \(before.rawValue) to \(walk.step.rawValue)") }
        setTestWalk(walk)
    }

    /// Mark Corner: the middle of the screen, through the same raycaster as Place Here; nothing is stored in the room.
    func markTestWalkCorner() {
        guard var walk = testWalkState, walk.showsMarkCorner, canPlace else { return }
        switch raycastForTheTestWalk() {
        case .success(let hit):
            // Review 1, I2: each corner keeps the box of the top it was marked on.
            let box = testWalkBox
            // Review 2, I4: judged on the live top the green stands on; the box's top only when none was read.
            let top = co2Guide?.spotOnTheTop?.y ?? box.map(TestWalk.topY(of:))
            switch walk.markCorner(hit.position, box: box, topY: top) {
            case .marked: break
            case .notAskedFor: return
            case .belowTheTop:
                // Review 1, M1: the ray went past the edge on to the floor behind it; the step stays.
                AppLog.record("sensor", String(format: "test walk corner not taken: %.3f m under the top", locale: Locale(identifier: "en_US_POSIX"),
                                               (top ?? hit.position.y) - hit.position.y))
                return
            }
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

    /// At close: the answers and the corners in one line, once. The coordinator, review 1: a visit counts only once
    /// placing opened; one closed before says `visit=none step=lookAround`. Review 2, m1: counted by the release build
    /// number and the copy.
    func recordTheTestWalk(build: Int?, copy: CO2GuideVisitMeasures.Copy?) {
        guard let walk = testWalkState else { return }
        testWalkState = nil
        var visit: Int?
        if walk.countsAsAVisit {
            var visits = (UserDefaults.standard.data(forKey: Self.testWalkVisitsKey)).flatMap { try? JSONDecoder().decode(TestWalkVisits.self, from: $0) }
                ?? TestWalkVisits()
            visit = visits.next(build: build, copy: copy, roomID: roomID)
            if let data = try? JSONEncoder().encode(visits) { UserDefaults.standard.set(data, forKey: Self.testWalkVisitsKey) }
        }
        AppLog.record("sensor", walk.recordLine(build: build, copy: copy, roomID: roomID, visit: visit))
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
