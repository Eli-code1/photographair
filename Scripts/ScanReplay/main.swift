import Foundation

// A deterministic, offline replay. This never opens a project, camera or network connection.
struct Tick: Encodable {
    let input: ScanReplay.Sample
    let decision: ScanStartup.Decision
    let segments: [ScanReplay.Segment]
}
struct Run: Encodable {
    let name: String
    let decision: ScanStartup.Decision
    let decidedMS: Int
    let ticks: [Tick]
}
func run(_ name: String, samples: [ScanReplay.Sample]) throws -> Run {
    var startup = ScanStartup()
    var last = -1
    var decided: Int?
    var ticks: [Tick] = []
    for s in samples {
        guard s.ms > last, s.ms >= 0, s.ms <= 60000, s.frameMS.map({ $0 >= 0 && $0 <= s.ms }) ?? true
        else { throw NSError(domain: "Invalid replay timestamp", code: 1) }
        last = s.ms
        let result = startup.poll(elapsed: .milliseconds(s.ms), scannerStarted: s.started,
                                  freshFrame: s.fresh, cancelled: s.cancelled)
        if decided == nil && result != .waiting { decided = s.ms }
        let segments = s.frameMS.map { ScanReplay.scene(frameMS: $0, scanning: result == .started, aspect: 1.2) } ?? []
        ticks.append(Tick(input: s, decision: result, segments: segments))
    }
    guard let decided else { throw NSError(domain: "Replay ended before a decision", code: 2) }
    return Run(name: name, decision: startup.decision, decidedMS: decided, ticks: ticks)
}
func write(_ run: Run, to directory: URL) throws {
    let file = directory.appendingPathComponent(run.name + ".json")
    try JSONEncoder().encode(run).write(to: file, options: .atomic)
    print("\(run.name)  \(run.decision.rawValue)  \(run.decidedMS) ms")
}

do {
    let args = CommandLine.arguments
    guard args.count == 2 || args.count == 3 else { throw NSError(domain: "Expected output folder and optional input JSON", code: 3) }
    let folder = URL(fileURLWithPath: args[1], isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if args.count == 3 {
        let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let samples = try JSONDecoder().decode([ScanReplay.Sample].self, from: data)
        try write(run("custom", samples: samples), to: folder)
    } else {
        let checks: [(ScanReplay, ScanStartup.Decision, Int)] = [
            (.normal,.started,600), (.delayed,.started,9500), (.framesOnly,.timeoutWithFrames,10000),
            (.silent,.timeoutWithoutFrames,10000), (.frozen,.timeoutWithFrames,10000),
            (.cancelled,.cancelled,2000), (.late,.timeoutWithFrames,10000)
        ]
        for (scenario, expected, ms) in checks {
            let result = try run(scenario.rawValue, samples: stride(from: 0, through: 11000, by: 50).map(scenario.sample))
            try write(result, to: folder)
            guard result.decision == expected, result.decidedMS == ms else {
                throw NSError(domain: "Unexpected decision for " + result.name, code: 4)
            }
        }
    }
} catch {
    FileHandle.standardError.write(Data("Replay failed: \(error)\n".utf8))
    exit(1)
}
