import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 128: the offline checks C1 to C5 on frozen copies of the owner's rooms, for every build
/// (`Scripts/frozen-room-checks.sh`). `IAM_FROZEN_ROOMS` names a folder of room folders, read in place;
/// `IAM_FROZEN_RESULTS` a folder outside the repository for C4's results files. Without the first the whole class is
/// skipped. Printed lines name rooms by letter only (Room A, B and on, by folder name). C1 fails on any wall crossed
/// or chevron on a wall or furniture; C5 fails when the chosen green has less than 80 percent on measured points; C2,
/// C3 and C4 report. docs/PLACEMENT-GUIDANCE.md, "Task 128", says why.
final class FrozenRoomChecksTests: XCTestCase {
    /// C1's replay to each room's chosen spot, by folder name, so C4's mean route doesn't replay it again (one run of
    /// the class is one process, and its tests run one after another).
    nonisolated(unsafe) private static var chosenReplays: [String: GuideRouteReplay.Result] = [:]

    private func rooms() throws -> [FrozenRoomChecks.Room] {
        guard let path = ProcessInfo.processInfo.environment["IAM_FROZEN_ROOMS"], !path.isEmpty else {
            throw XCTSkip("no folder of rooms in IAM_FROZEN_ROOMS")
        }
        let rooms = try FrozenRoomChecks.rooms(in: URL(fileURLWithPath: path, isDirectory: true))
        XCTAssertFalse(rooms.isEmpty, "no room folders in IAM_FROZEN_ROOMS")
        return rooms
    }

    /// The checked rooms with their geometry; a skipped room gets one line saying why.
    private func checked(_ check: String) throws -> [(room: FrozenRoomChecks.Room, geometry: RoomGeometry)] {
        try rooms().compactMap { room in
            guard room.skipReason == nil, let geometry = room.geometry else {
                print("\(check) \(room.label): skipped (\(room.skipReason ?? "no geometry"))")
                return nil
            }
            return (room, geometry)
        }
    }

    private func cm(_ meters: Float?) -> String {
        meters.map { String(format: "%.1f cm", $0 * 100) } ?? "none"
    }

    // MARK: - C1

    func testC1TheArrowsReplayInEveryRoom() throws {
        for (room, geometry) in try checked("C1") {
            let targets = FrozenRoomChecks.choice(in: geometry).targets
            guard let replay = GuideRouteReplay(geometry: geometry), !targets.isEmpty else {
                print("C1 \(room.label): no spot to lead to")
                continue
            }
            var starts = 0, failing = 0
            var wall: Float?, furniture: Float?
            var faults: [String: Int] = [:]
            for (index, target) in targets.enumerated() {
                guard let result = replay.replay(to: target) else { continue }
                if index == 0 { Self.chosenReplays[room.folderName] = result }
                starts += result.starts
                failing += result.failingCount
                wall = [wall, result.worstWallClearanceMeters].compactMap { $0 }.min()
                furniture = [furniture, result.worstFurnitureClearanceMeters].compactMap { $0 }.min()
                for (fault, count) in result.faults { faults[fault.components(separatedBy: "@")[0], default: 0] += count }
                for example in result.examples where result.failingCount > 0 { print("C1 \(room.label):   \(example)") }
            }
            let faultWords = faults.isEmpty ? "no faults" : faults.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            print("C1 \(room.label): \(targets.count) \(targets.count == 1 ? "spot" : "spots"), \(starts) starts, worst wall clearance \(cm(wall)), "
                  + "worst furniture clearance \(cm(furniture)), \(faultWords)")
            XCTAssertGreaterThan(starts, 0, room.label)
            XCTAssertEqual(failing, 0, "\(room.label): a route crosses a wall or a chevron lies on a wall or furniture")
        }
    }

    // MARK: - C2

    func testC2TheSpotsErrorBudget() throws {
        for (room, geometry) in try checked("C2") {
            let choice = FrozenRoomChecks.choice(in: geometry)
            guard let target = choice.target else { print("C2 \(room.label): no spot"); continue }
            guard let budget = FrozenRoomChecks.budget(of: target, in: choice.spots, geometry: geometry, confidences: room.confidences) else {
                print("C2 \(room.label): the spot is on the floor, no top to judge")
                continue
            }
            let kind = target.isMarkedSpot ? "marked spot" : "green"
            print(String(format: "C2 %@: %@ on a %@ (%@ confidence), %.1f m from the scan's start; %.2f m deep, %.2f m wide; "
                         + "%.1f cm to the green's edge, %.1f cm to the top's edge; budget %.1f cm; %@",
                         room.label, kind, FrozenRoomChecks.category(of: target.objectID, in: geometry), budget.confidence,
                         budget.distanceFromOriginMeters, budget.greenDepthMeters, budget.greenWidthMeters,
                         budget.greenRoomMeters * 100, budget.topRoomMeters * 100, budget.budgetMeters * 100, budget.verdict.words))
            guard budget.verdict != .onTheGreen else { continue }
            if let better = FrozenRoomChecks.betterTop(than: target, choice: choice, geometry: geometry, confidences: room.confidences) {
                let why = [better.isNearer ? "nearer" : nil, better.isWider ? "deeper green" : nil].compactMap { $0 }.joined(separator: " and ")
                print(String(format: "C2 %@:   a %@ top was there: a %@ %.1f m out, %.2f m deep, budget %.1f cm, %@",
                             room.label, why, FrozenRoomChecks.category(of: better.target.objectID, in: geometry),
                             better.budget.distanceFromOriginMeters, better.budget.greenDepthMeters, better.budget.budgetMeters * 100,
                             better.budget.verdict.words))
            } else {
                print("C2 \(room.label):   no nearer or wider top holds it better")
            }
        }
    }

    // MARK: - C3

    func testC3TheSpotHoldsUpAgainstBoxError() throws {
        for (room, geometry) in try checked("C3") {
            let choice = FrozenRoomChecks.choice(in: geometry)
            let results = FrozenRoomChecks.robustness(geometry: geometry, choice: choice)
            guard !results.isEmpty else { print("C3 \(room.label): no spot on a top"); continue }
            let same = results.filter(\.sameTop).count
            let standing = results.filter(\.sensorOnTheMovedTop).count
            let worst = results.map(\.greenShareOnTheMovedTop).min() ?? 0
            print(String(format: "C3 %@: %d moves of every box; same top in %d, the sensor on its moved top in %d, "
                         + "at least %.0f%% of the green over its moved top", room.label, results.count, same, standing, worst * 100))
            for result in results where !result.sameTop || !result.sensorOnTheMovedTop || result.greenShareOnTheMovedTop < FrozenRoomChecks.greenShareToReport {
                var what: [String] = []
                if !result.sameTop { what.append("the spot goes to a \(FrozenRoomChecks.category(of: result.chosenTopID, in: geometry))") }
                if !result.sensorOnTheMovedTop { what.append("the sensor hangs off the moved top") }
                if result.greenShareOnTheMovedTop < FrozenRoomChecks.greenShareToReport {
                    what.append(String(format: "%.0f%% of the green over the moved top", result.greenShareOnTheMovedTop * 100))
                }
                print("C3 \(room.label):   \(result.variant.name): \(what.joined(separator: ", "))")
            }
        }
    }

    // MARK: - C4

    func testC4TheSameAnswerAsLastBuild() throws {
        let rooms = try checked("C4")
        // The rooms are there, so a missing results folder is a mistake in the run, not a reason to skip.
        guard let path = ProcessInfo.processInfo.environment["IAM_FROZEN_RESULTS"], !path.isEmpty else {
            XCTFail("IAM_FROZEN_ROOMS is set but IAM_FROZEN_RESULTS isn't: C4 needs a folder outside the repository for its results")
            return
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        var results: [String: FrozenRoomChecks.RoomResult] = [:]
        var labels: [String: String] = [:]
        for (room, geometry) in rooms {
            labels[room.folderName] = room.label
            let choice = FrozenRoomChecks.choice(in: geometry)
            let mean = Self.chosenReplays[room.folderName]?.meanRouteMeters
                ?? choice.target.flatMap { target in GuideRouteReplay(geometry: geometry)?.replay(to: target)?.meanRouteMeters }
            guard let result = FrozenRoomChecks.roomResult(geometry: geometry, choice: choice, meanRouteMeters: mean) else {
                print("C4 \(room.label): no spot")
                continue
            }
            results[room.folderName] = result
            print(String(format: "C4 %@: spot on %@ at (%.2f, %.2f, %.2f), route from the scan's start %@, mean route %@, "
                         + "chosen green %.3f m2, all green %.3f m2 in %d %@",
                         room.label, result.spotTop == nil ? "the floor" : "a " + (result.spotCategory ?? "top"), result.spotX, result.spotY, result.spotZ,
                         result.routeFromOriginMeters.map { String(format: "%.2f m", $0) } ?? "none",
                         result.meanRouteMeters.map { String(format: "%.2f m", $0) } ?? "none",
                         result.chosenPatchAreaSquareMeters, result.greenAreaSquareMeters, result.patches, result.patches == 1 ? "patch" : "patches"))
        }
        let now = Date()
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(identifier: "UTC")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let label = ProcessInfo.processInfo.environment["IAM_FROZEN_LABEL"].flatMap { $0.isEmpty ? nil : $0 } ?? "unlabelled"
        let file = FrozenRoomChecks.ResultsFile(savedAt: ISO8601DateFormatter().string(from: now), label: label, rooms: results)
        let url = try FrozenRoomChecks.write(file, to: folder, stamp: stamp.string(from: now))
        guard let earlierURL = FrozenRoomChecks.newestEarlier(in: folder, than: url) else {
            print("C4 first run: \(url.lastPathComponent) is the baseline")
            return
        }
        let earlier = try FrozenRoomChecks.read(earlierURL)
        let changes = FrozenRoomChecks.changes(from: earlier, to: file, labels: labels)
        print("C4 compared with \(earlierURL.lastPathComponent) (\(earlier.label)): " + (changes.isEmpty ? "no change" : "\(changes.count) changes"))
        for change in changes { print("C4   \(change)") }
    }

    // MARK: - C5

    func testC5TheBoxAgainstMeasuredPoints() throws {
        for (room, _) in try checked("C5") {
            print("C5 \(room.label): \(FrozenRoomChecks.supportLine(for: room) ?? "no spot")")
            if let share = FrozenRoomChecks.chosenSupportShare(for: room) {
                XCTAssertGreaterThanOrEqual(share, FrozenRoomChecks.minimumSupportShare,
                                            "\(room.label): the chosen green has too little of it on measured points")
            }
        }
    }
}
