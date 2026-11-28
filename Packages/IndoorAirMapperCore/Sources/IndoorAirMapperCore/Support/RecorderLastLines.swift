import Foundation

/// Task 131: the last line of each kind in the flight recorder's files, for Settings > Diagnostics: the visit score
/// (task 127), the vent score (task 130) and the test walk (task 131). Read only; the files stay as they are.
public enum RecorderLastLines {
    public static let visitScorePrefix = "visit score:"
    public static let ventScorePrefix = VentOutlineScore.linePrefix
    /// Review 1, M5: the test walk's only where it can be (a dev copy), so a TestFlight build neither shows its row nor
    /// reads every file looking for it.
    public static func prefixes(testWalk: Bool) -> [String] {
        [visitScorePrefix, ventScorePrefix] + (testWalk ? [TestWalkText.linePrefix] : [])
    }

    /// One row of Diagnostics: its label and the line without its start, or "None yet".
    public struct Row: Equatable, Sendable {
        public let label: String
        public let value: String
    }

    /// The last message of each prefix in a recorder file's text (`time | category | message` lines), whole.
    public static func lastMessages(in text: String, prefixes: [String]) -> [String: String] {
        var found: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            let message = parts[2].trimmingCharacters(in: .whitespaces)
            for prefix in prefixes where found[prefix] == nil && message.hasPrefix(prefix) {
                found[prefix] = message
            }
            if found.count == prefixes.count { break }
        }
        return found
    }

    /// The same over the recorder's files in `directory`, the newest launch first; an older file fills only what the
    /// newer ones lack.
    public static func lastMessages(inRecorderDirectory directory: URL, prefixes: [String]) -> [String: String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        // The names carry the time of the launch, so sorting by name sorts by age (`FlightRecorder`).
        let files = names.filter { $0.hasPrefix(FlightRecorder.filePrefix) && $0.hasSuffix(FlightRecorder.fileSuffix) }.sorted().reversed()
        var found: [String: String] = [:]
        for name in files {
            let missing = prefixes.filter { found[$0] == nil }
            guard !missing.isEmpty else { break }
            guard let data = FileManager.default.contents(atPath: directory.appendingPathComponent(name).path) else { continue }
            for (prefix, message) in lastMessages(in: String(decoding: data, as: UTF8.self), prefixes: missing) {
                found[prefix] = message
            }
        }
        return found
    }

    /// The line without its start.
    public static func value(of message: String, prefix: String) -> String {
        guard message.hasPrefix(prefix) else { return message }
        return message.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    }

    /// Diagnostics' rows, in this order: visit score, vent score, and test walk on a dev copy.
    public static func rows(_ found: [String: String], testWalk: Bool) -> [Row] {
        let labels = [TestWalkText.visitScoreRow, TestWalkText.ventScoreRow, TestWalkText.testWalkRow]
        return zip(prefixes(testWalk: testWalk), labels).map { prefix, label in
            Row(label: label, value: found[prefix].map { value(of: $0, prefix: prefix) } ?? TestWalkText.noLineYet)
        }
    }
}
