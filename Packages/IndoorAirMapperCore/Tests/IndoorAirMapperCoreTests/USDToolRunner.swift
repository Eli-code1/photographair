import Foundation
import XCTest

/// Runs Apple's USD command line tools, which come with macOS. They are the independent judge
/// of the files this package writes: the package has its own writer, so only a reader that was
/// written by somebody else can say whether the files are right.
enum USDToolRunner {
    struct Output {
        var status: Int32
        var text: String
    }

    /// Skips when the tool is not on this machine, so the suite still runs elsewhere, and fails in the release checks.
    static func run(_ tool: String, _ arguments: [String], timeoutSeconds: TimeInterval = 300) throws -> Output {
        #if os(macOS)
        let path = "/usr/bin/\(tool)"
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw ReleaseSkipRules.cannotRun("\(tool) is not installed on this machine")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        // Read while the tool runs. A tool that fills the pipe and is never read would wait forever.
        let collected = Collected()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            collected.append(handle.availableData)
        }
        try process.run()
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            pipe.fileHandleForReading.readabilityHandler = nil
            throw ToolError.timedOut(tool: tool, seconds: timeoutSeconds)
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        collected.append(pipe.fileHandleForReading.readDataToEndOfFile())
        return Output(status: process.terminationStatus, text: collected.text)
        #else
        throw ReleaseSkipRules.cannotRun("USD tools are only on macOS")
        #endif
    }

    enum ToolError: Error {
        case timedOut(tool: String, seconds: TimeInterval)
    }

    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ more: Data) {
            lock.lock()
            data.append(more)
            lock.unlock()
        }

        var text: String {
            lock.lock()
            defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }
}
