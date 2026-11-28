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
    private func checked(_ check: String, from all: [FrozenRoomChecks.Room]? = nil) throws -> [(room: FrozenRoomChecks.Room, geometry: RoomGeometry)] {
        let checked: [(room: FrozenRoomChecks.Room, geometry: RoomGeometry)] = try (all ?? rooms()).compactMap { room in
            guard room.skipReason == nil, let geometry = room.geometry else {
                print("\(check) \(room.label): skipped (\(room.skipReason ?? "no geometry"))")
                return nil
            }
            return (room, geometry)
        }
        // Review 1, M4: a folder one level off (every room skipped) is a mistake in the run, never a pass.
        XCTAssertFalse(checked.isEmpty, "\(check): no room in IAM_FROZEN_ROOMS can be checked")
        return checked
    }

    private func cm(_ meters: Float?) -> String {
        meters.map { String(format: "%.1f cm", $0 * 100) } ?? "none"
    }

    // MARK: - C1

    func testC1TheArrowsReplayInEveryRoom() throws {
        for (room, geometry) in try checked("C1") {
            let choice = FrozenRoomChecks.choice(in: geometry)
            guard !choice.targets.isEmpty else {
                print("C1 \(room.label): no spot to lead to")
                continue
            }
            let arrows = FrozenRoomChecks.arrows(in: geometry, choice: choice)
            let results = arrows.spots.compactMap(\.result)
            if let first = arrows.spots.first?.result { Self.chosenReplays[room.folderName] = first }
            let wall = results.compactMap(\.worstWallClearanceMeters).min()
            let furniture = results.compactMap(\.worstFurnitureClearanceMeters).min()
            let ownTop = results.compactMap(\.worstOwnTopClearanceMeters).min()
            var faults: [String: Int] = [:], outside: [String: Int] = [:]
            for result in results {
                for (fault, count) in result.faults { faults[fault.components(separatedBy: "@")[0], default: 0] += count }
                for (fault, count) in result.faultsOutside { outside[fault.components(separatedBy: "@")[0], default: 0] += count }
            }
            // Review 1, I3: the starts of each spot, and how many of them end out of arm's reach of it.
            let perSpot = arrows.spots.map { spot in
                spot.result.map { "\($0.starts)" + ($0.count(of: "endsFarFromTheSpot") > 0 ? " (\($0.count(of: "endsFarFromTheSpot")) end far)" : "") }
                    ?? "no guide"
            }.joined(separator: ", ")
            // Review 1 of task 132: how many of each fault came from starts outside the walls.
            let faultWords = faults.isEmpty ? "no faults" : faults.sorted { $0.key < $1.key }.map { fault in
                "\(fault.key) \(fault.value)" + ((outside[fault.key] ?? 0) > 0 ? " (\(outside[fault.key] ?? 0) from outside the walls)" : "")
            }.joined(separator: ", ")
            let spotWord = arrows.spots.count == 1 ? "spot" : "spots"
            print("C1 \(room.label): \(arrows.spots.count) \(spotWord), starts \(perSpot); worst wall clearance \(cm(wall)), "
                  + "worst furniture clearance \(cm(furniture)), nearest the spot's own top \(cm(ownTop)); \(faultWords)")
            for spot in arrows.spots {
                guard let result = spot.result, result.failingCount > 0 else { continue }
                for example in result.examples { print("C1 \(room.label):   spot \(spot.number) \(example)") }
            }
            for failure in arrows.failures {
                XCTFail("\(room.label) \(failure)")
            }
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
            // Review 1, M5: every box moved together, then the chosen top alone.
            for (alone, words) in [(false, "moves of every box"), (true, "moves of the chosen top alone")] {
                let some = results.filter { $0.alone == alone }
                let same = some.filter(\.sameTop).count
                let standing = some.filter(\.sensorOnTheMovedTop).count
                let worst = some.map(\.greenShareOnTheMovedTop).min() ?? 0
                print(String(format: "C3 %@: %d %@; same top in %d, the sensor on its moved top in %d, "
                             + "at least %.0f%% of the green over its moved top", room.label, some.count, words, same, standing, worst * 100))
            }
            for result in results where !result.sameTop || !result.sensorOnTheMovedTop || result.greenShareOnTheMovedTop < FrozenRoomChecks.greenShareToReport {
                var what: [String] = []
                if !result.sameTop { what.append("the spot goes to a \(FrozenRoomChecks.category(of: result.chosenTopID, in: geometry))") }
                if !result.sensorOnTheMovedTop { what.append("the sensor hangs off the moved top") }
                if result.greenShareOnTheMovedTop < FrozenRoomChecks.greenShareToReport {
                    what.append(String(format: "%.0f%% of the green over the moved top", result.greenShareOnTheMovedTop * 100))
                }
                print("C3 \(room.label):   \(result.alone ? "the top alone " : "")\(result.variant.name): \(what.joined(separator: ", "))")
            }
        }
    }

    // MARK: - C4

    func testC4TheSameAnswerAsLastBuild() throws {
        let all = try self.rooms()
        let rooms = try checked("C4", from: all)
        // The rooms are there, so a missing results folder is a mistake in the run, not a reason to skip.
        guard let path = ProcessInfo.processInfo.environment["IAM_FROZEN_RESULTS"], !path.isEmpty else {
            XCTFail("IAM_FROZEN_ROOMS is set but IAM_FROZEN_RESULTS isn't: C4 needs a folder outside the repository for its results")
            return
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        var results: [String: FrozenRoomChecks.RoomResult] = [:]
        // Review 1, I1: every folder's letter, skipped ones too, so no folder name is ever printed.
        let labels = Dictionary(uniqueKeysWithValues: all.map { ($0.folderName, $0.label) })
        for (room, geometry) in rooms {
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
        // Review 1, M4: no file for a run with no result, so the next right run doesn't call every room new.
        guard !results.isEmpty else {
            XCTFail("C4: no room gave a result, so nothing is written")
            return
        }
        let now = Date()
        let label = ProcessInfo.processInfo.environment["IAM_FROZEN_LABEL"].flatMap { $0.isEmpty ? nil : $0 } ?? "unlabelled"
        let file = FrozenRoomChecks.ResultsFile(savedAt: ISO8601DateFormatter().string(from: now), label: label, rooms: results)
        let url = try FrozenRoomChecks.write(file, to: folder, stamp: FrozenRoomChecks.stamp(for: now))
        guard let earlierURL = FrozenRoomChecks.newestEarlier(in: folder, than: url) else {
            print("C4 first run: \(url.lastPathComponent) is the baseline")
            return
        }
        let earlier = try FrozenRoomChecks.read(earlierURL)
        let skipReasons = Dictionary(uniqueKeysWithValues: all.compactMap { room in room.skipReason.map { (room.folderName, $0) } })
        let changes = FrozenRoomChecks.changes(from: earlier, to: file, labels: labels, skipReasons: skipReasons)
        print("C4 compared with \(earlierURL.lastPathComponent) (\(earlier.label)): " + (changes.isEmpty ? "no change" : "\(changes.count) changes"))
        for change in changes { print("C4   \(change)") }
    }

    // MARK: - C5

    func testC5TheBoxAgainstMeasuredPoints() throws {
        for (room, _) in try checked("C5") {
            print("C5 \(room.label): \(FrozenRoomChecks.supportLine(for: room) ?? "no spot")")
            // Review 1, I2: a points file that couldn't be read whole fails, never passes quietly.
            if room.hasLevelPointsFile, room.levelPoints == nil {
                XCTFail("\(room.label): \(room.levelPointsError ?? "level-points.json unreadable")")
            }
            if let share = FrozenRoomChecks.chosenSupportShare(for: room) {
                XCTAssertGreaterThanOrEqual(share, FrozenRoomChecks.minimumSupportShare,
                                            "\(room.label): the chosen green has too little of it on measured points")
            }
        }
    }
}
