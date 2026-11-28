import XCTest
@testable import IndoorAirMapperCore

/// Task 126: prints the report card of real flight logs read from disk. Nothing of any log is in the repository:
/// without `IAM_SCORE_LOGS` the test is skipped.
///
/// - `IAM_SCORE_LOGS`: a folder of `flight-*.log` files (one build), or a folder of such folders (one build each,
///   in number order: b98, b99, b100), or several folders separated by ":" (one build each, in that order). Each
///   build is compared with the one before it. The cards keep that order, never the order of the folders' names
///   (`VisitLogCards`). A log pulled with more than one build counts once, for the earliest folder it is in, read
///   from its longest copy. A visit whose "visit score:" line names its build (`build=102`) goes to that build's card
///   instead: the folder whose name has that number, or a card of its own after the folder with the nearest lower
///   number.
/// - `IAM_SCORE_PREVIOUS` (optional): a folder of logs to compare the first build with.
/// - `IAM_SCORE_OUT` (optional): a file the cards are also written to.
///
/// Run it on this Mac, since the logs stay here:
/// `buildq run --lock --here --light --note "..." -- env IAM_SCORE_LOGS=<folders> swift test --package-path
/// Packages/IndoorAirMapperCore --filter VisitScoreLogsTests`
final class VisitScoreLogsTests: XCTestCase {
    private struct Build {
        let name: String
        let folder: URL
    }

    private let manager = FileManager.default

    private func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return manager.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    private func logs(in folder: URL) -> [URL] {
        let names = (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix("flight-") && $0.hasSuffix(".log") }.sorted().map { folder.appendingPathComponent($0) }
    }

    /// The first whole number in a name, so b98 comes before b100.
    private func order(_ name: String) -> Int {
        Int(name.drop { !$0.isNumber }.prefix { $0.isNumber }) ?? Int.max
    }

    private func builds(_ setting: String) -> [Build] {
        setting.split(separator: ":").flatMap { part -> [Build] in
            let folder = URL(fileURLWithPath: String(part))
            guard isFolder(folder) else { return [] }
            if !logs(in: folder).isEmpty { return [Build(name: folder.lastPathComponent, folder: folder)] }
            let names = ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { isFolder(folder.appendingPathComponent($0)) && !logs(in: folder.appendingPathComponent($0)).isEmpty }
                .sorted { (order($0), $0) < (order($1), $1) }
            return names.map { Build(name: $0, folder: folder.appendingPathComponent($0)) }
        }
    }

    func testPrintTheReportCardOfTheLogsInIAMScoreLogs() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let setting = environment["IAM_SCORE_LOGS"], !setting.isEmpty else { throw XCTSkip("no folder of flight logs in IAM_SCORE_LOGS") }
        let builds = builds(setting)
        XCTAssertFalse(builds.isEmpty, "IAM_SCORE_LOGS holds no flight-*.log files")

        var rooms = VisitRoomNames()
        var previous: [VisitScore]?
        var previousScans: [ScanVentScore]?
        if let path = environment["IAM_SCORE_PREVIOUS"], !path.isEmpty {
            let files = try logs(in: URL(fileURLWithPath: path)).map {
                VisitLogCards.Log(name: $0.lastPathComponent, text: try String(contentsOf: $0, encoding: .utf8))
            }
            // Review 3, M2: the scans of those logs too, so the first card's vents have something to compare with.
            let before = VisitLogCards.previous(files)
            for visit in before.visits { _ = rooms.name(for: visit.roomID) }
            for scan in before.scans { _ = rooms.name(for: scan.roomID) }
            previous = before.visits
            previousScans = before.scans
        }

        // Review 2, I1: the cards keep the order of the list; `VisitLogCards` decides what goes where.
        let folders = try builds.map { build in
            VisitLogCards.Folder(name: build.name, logs: try logs(in: build.folder).map {
                VisitLogCards.Log(name: $0.lastPathComponent, text: try String(contentsOf: $0, encoding: .utf8))
            })
        }
        var cards: [String] = ["# Visit report card", ""]
        for card in VisitLogCards.cards(folders) {
            let visits = card.visits
            cards.append(VisitReportCard.markdown(title: card.title, visits: visits, previous: previous, rooms: &rooms, notes: card.notes,
                                                  scans: card.scans, previousScans: previousScans))
            // A build with no visits (or scans) leaves the next one compared with the last build that had some.
            if !visits.isEmpty { previous = visits }
            if !card.scans.isEmpty { previousScans = card.scans }
        }
        let text = cards.joined(separator: "\n")
        print(text)
        if let out = environment["IAM_SCORE_OUT"], !out.isEmpty {
            try text.write(to: URL(fileURLWithPath: out), atomically: true, encoding: .utf8)
        }
    }
}
