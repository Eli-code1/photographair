import Foundation

/// Task 126: puts the visits of several folders of flight logs on one card per build, in the order the folders are
/// given. The runner (`VisitScoreLogsTests`) reads the files; this decides, without touching the disk, which visit
/// goes on which card and in what order the cards come.
///
/// - The folder cards keep the order of the list they come in, never the order of their names. Two folders with
///   the same name stay two cards.
/// - A scan's vent score line (task 130) goes on the card of the folder its log counts for, or, when it names its
///   build, on that build's card by the same rule as a visit.
/// - A log in more than one folder (a pull from the iPad often brings the last build's log again) counts once, for
///   the earliest folder it is in, read from its longest copy (the app may still have been writing at the first pull).
/// - A visit whose "visit score:" line names its build (`build=103`) goes on the card of the first folder whose name
///   carries that number (b103, b103diag). With no such folder it gets a card of its own, right after the folder card
///   with the nearest lower number (after other such cards with lower builds), or at the end when no folder number
///   is below it.
public enum VisitLogCards {
    public struct Log: Sendable {
        public let name: String
        public let text: String

        public init(name: String, text: String) {
            self.name = name
            self.text = text
        }
    }

    public struct Folder: Sendable {
        public let name: String
        public let logs: [Log]

        public init(name: String, logs: [Log]) {
            self.name = name
            self.logs = logs
        }
    }

    public struct Card: Sendable {
        public let title: String
        public var visits: [VisitScore]
        public var notes: [String]
        /// The scans' vent score lines (task 130), on the card of the folder their log counts for.
        public var scans: [ScanVentScore] = []
    }

    /// The first whole number in a folder's name (b98diag gives 98), or nil.
    public static func number(in name: String) -> Int? {
        let digits = name.drop { !$0.isNumber }.prefix { $0.isNumber }
        return digits.count <= 9 ? Int(digits) : nil
    }

    public static func cards(_ folders: [Folder]) -> [Card] {
        // Each log once: the earliest folder it is in, the longest copy.
        var firstFolder: [String: Int] = [:]
        var longest: [String: String] = [:]
        var copies: [String: Int] = [:]
        for (index, folder) in folders.enumerated() {
            for log in folder.logs {
                if firstFolder[log.name] == nil { firstFolder[log.name] = index }
                copies[log.name, default: 0] += 1
                if longest[log.name].map({ log.text.utf8.count > $0.utf8.count }) ?? true { longest[log.name] = log.text }
            }
        }

        var folderCards = folders.enumerated().map { index, folder -> Card in
            let names = firstFolder.filter { $0.value == index }.map(\.key)
            var notes = ["Logs read: \(names.count)."]
            let twice = names.filter { (copies[$0] ?? 0) > 1 }.count
            if twice > 0 { notes.append("Logs also pulled with a later build, counted here once, from the longest copy: \(twice).") }
            return Card(title: "Logs in \(folder.name)", visits: [], notes: notes)
        }
        let numbers = folders.map { number(in: $0.name) }
        var namedCards: [Int: Card] = [:]
        var moved: [Int: [Int: Int]] = [:]
        var movedScans: [Int: [Int: Int]] = [:]

        for name in firstFolder.keys.sorted() {
            guard let text = longest[name], let index = firstFolder[name] else { continue }
            for scan in ScanVentScorer.scans(inLog: text) {
                guard let build = scan.build, build != numbers[index] else {
                    folderCards[index].scans.append(scan)
                    continue
                }
                movedScans[index, default: [:]][build, default: 0] += 1
                if let target = numbers.firstIndex(of: build) {
                    folderCards[target].scans.append(scan)
                } else {
                    namedCards[build, default: Card(title: "Build \(build), named by its score lines", visits: [], notes: [])].scans.append(scan)
                }
            }
            for visit in VisitScorer.visits(inLog: text) {
                guard let build = visit.build, build != numbers[index] else {
                    folderCards[index].visits.append(visit)
                    continue
                }
                moved[index, default: [:]][build, default: 0] += 1
                if let target = numbers.firstIndex(of: build) {
                    folderCards[target].visits.append(visit)
                } else {
                    namedCards[build, default: Card(title: "Build \(build), named by its score lines", visits: [], notes: [])].visits.append(visit)
                }
            }
        }
        for (index, builds) in moved {
            for (build, count) in builds.sorted(by: { $0.key < $1.key }) {
                folderCards[index].notes.append("Visits moved to build \(build), which their visit score line names: \(count).")
            }
        }
        for (index, builds) in movedScans {
            for (build, count) in builds.sorted(by: { $0.key < $1.key }) {
                folderCards[index].notes.append("Scans moved to build \(build), which their vent score line names: \(count).")
            }
        }

        // The named cards go after the folder card with the nearest lower number, in build order, or at the end.
        var placed: [Int: [Card]] = [:]
        var atTheEnd: [Card] = []
        for build in namedCards.keys.sorted() {
            guard let card = namedCards[build] else { continue }
            let lower = numbers.indices.filter { numbers[$0].map { $0 < build } ?? false }
            if let nearest = lower.compactMap({ numbers[$0] }).max(),
               let after = lower.last(where: { numbers[$0] == nearest }) {
                placed[after, default: []].append(card)
            } else {
                atTheEnd.append(card)
            }
        }
        var ordered: [Card] = []
        for (index, card) in folderCards.enumerated() {
            ordered.append(card)
            ordered += placed[index] ?? []
        }
        return ordered + atTheEnd
    }
}
