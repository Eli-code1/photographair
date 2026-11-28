import XCTest
@testable import IndoorAirMapperCore

/// Task 126: prints the report card of real flight logs read from disk. Nothing of any log is in the repository:
/// without `IAM_SCORE_LOGS` the test is skipped.
///
/// - `IAM_SCORE_LOGS`: a folder of `flight-*.log` files (one build), or a folder of such folders (one build each,
///   in number order: b98, b99, b100), or several folders separated by ":" (one build each, in that order). Each
///   build is compared with the one before it. A log pulled with more than one build counts once, for the earliest
///   folder it is in, read from its longest copy (the app may still have been writing when the first pull was made).
///   A visit whose "visit score:" line names its build (`build=102`) goes to that build's card instead: the folder
///   whose name has that number, or a card of its own.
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

    private func visits(of files: [URL]) throws -> [VisitScore] {
        try files.flatMap { VisitScorer.visits(inLog: try String(contentsOf: $0, encoding: .utf8)) }
    }

    private func size(_ url: URL) -> Int {
        ((try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// One card: a folder, or a build named by the visit score line with no folder of its own.
    private struct Card: Hashable {
        let order: Int
        let title: String
    }

    func testPrintTheReportCardOfTheLogsInIAMScoreLogs() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let setting = environment["IAM_SCORE_LOGS"], !setting.isEmpty else { throw XCTSkip("no folder of flight logs in IAM_SCORE_LOGS") }
        let builds = builds(setting)
        XCTAssertFalse(builds.isEmpty, "IAM_SCORE_LOGS holds no flight-*.log files")

        var rooms = VisitRoomNames()
        var previous: [VisitScore]?
        if let path = environment["IAM_SCORE_PREVIOUS"], !path.isEmpty {
            let before = try visits(of: logs(in: URL(fileURLWithPath: path)))
            for visit in before { _ = rooms.name(for: visit.roomID) }
            previous = before
        }

        // Review 1, M2: each log once, for the earliest folder it is in, from its longest copy.
        var firstFolder: [String: Int] = [:]
        var longest: [String: URL] = [:]
        var folderCount: [String: Int] = [:]
        for (index, build) in builds.enumerated() {
            for url in logs(in: build.folder) {
                let name = url.lastPathComponent
                if firstFolder[name] == nil { firstFolder[name] = index }
                folderCount[name, default: 0] += 1
                if longest[name].map({ size(url) > size($0) }) ?? true { longest[name] = url }
            }
        }
        let folderCards = builds.map { Card(order: order($0.name), title: "Logs in \($0.name)") }
        var cardVisits: [Card: [VisitScore]] = [:]
        var notes: [Card: [String]] = [:]
        for card in folderCards { cardVisits[card] = [] }
        for (index, card) in folderCards.enumerated() {
            let names = firstFolder.filter { $0.value == index }.map(\.key)
            var lines = ["Logs read: \(names.count)."]
            let twice = names.filter { (folderCount[$0] ?? 0) > 1 }.count
            if twice > 0 { lines.append("Logs also pulled with a later build, counted here once, from the longest copy: \(twice).") }
            notes[card] = lines
        }
        for name in firstFolder.keys.sorted() {
            guard let url = longest[name], let index = firstFolder[name] else { continue }
            for visit in try visits(of: [url]) {
                var card = folderCards[index]
                if let build = visit.build, build != card.order {
                    card = folderCards.first { $0.order == build } ?? Card(order: build, title: "Build \(build), named by the visit score line")
                    notes[folderCards[index], default: []].append("A visit moved to build \(build), which its visit score line names.")
                }
                cardVisits[card, default: []].append(visit)
            }
        }

        var cards: [String] = ["# Visit report card", ""]
        for card in cardVisits.keys.sorted(by: { ($0.order, $0.title) < ($1.order, $1.title) }) {
            let visits = cardVisits[card] ?? []
            cards.append(VisitReportCard.markdown(title: card.title, visits: visits, previous: previous, rooms: &rooms, notes: notes[card] ?? []))
            // A build with no visits leaves the next one compared with the last build that had some.
            if !visits.isEmpty { previous = visits }
        }
        let text = cards.joined(separator: "\n")
        print(text)
        if let out = environment["IAM_SCORE_OUT"], !out.isEmpty {
            try text.write(to: URL(fileURLWithPath: out), atomically: true, encoding: .utf8)
        }
    }
}
