#if DEBUG
import Foundation

/// UI tests only (`-uiTestingLabKeyKey <key>`): answers every request like a LabKey that accepted
/// it, so the Settings section can be shown with a key and nothing reaches the network.
/// With `-uiTestingLabRefusesRows` every list refuses its rows (task 87), so the status line can
/// be seen saying so.
final class SyncUITestStub: URLProtocol {
    static let refusesRowsArgument = "-uiTestingLabRefusesRows"
    /// Task b85a: Settings shows what the stub was sent (`summary`), for the UI test of a room that stays.
    static let showsSendsArgument = "-uiTestingStubShowsSends"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var putPaths: [String] = []
    /// Task 94 (code audit TEST-6): the rooms named in the rows the stub was sent, so "nothing of the room reached the
    /// lab" sees rows too, not only files.
    nonisolated(unsafe) private static var rowRoomIDs: Set<String> = []
    /// Audit TEST-11: every request the stub was handed, of any kind, so "sends nothing" can be read as nothing at all.
    nonisolated(unsafe) private static var requests = 0

    /// "requests=0": how many requests reached the stub.
    static var requestSummary: String {
        "requests=\(lock.withLock { requests })"
    }

    /// "rooms=1 projects=1 roomRows=1": how many rooms had a file put, how many project.json files were put, and how
    /// many rooms had a row appended (RoomVersions, VentVersions, Pictures and the rest).
    static var summary: String {
        let paths = lock.withLock { putPaths }
        let rowRooms = lock.withLock { rowRoomIDs.count }
        let rooms = Set(paths.compactMap { path -> String? in
            guard let range = path.range(of: "/rooms/") else { return nil }
            return path[range.upperBound...].split(separator: "/").first.map(String.init)
        })
        let projects = paths.filter { $0.contains("/project/project.") }.count
        return "rooms=\(rooms.count) projects=\(projects) roomRows=\(rowRooms)"
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.withLock { Self.requests += 1 }
        if request.httpMethod == "PUT", let path = request.url?.path {
            Self.lock.withLock { Self.putPaths.append(path) }
        }
        if request.httpMethod == "POST", request.url?.path.hasSuffix("insertRows.api") == true, let body = Self.body(of: request),
           let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let rows = object["rows"] as? [[String: Any]] {
            let rooms = rows.compactMap { $0["roomID"] as? String }
            Self.lock.withLock { Self.rowRoomIDs.formUnion(rooms) }
        }
        let refuses = request.httpMethod == "POST" && ProcessInfo.processInfo.arguments.contains(Self.refusesRowsArgument)
        let status = request.httpMethod == "PUT" ? 201 : refuses ? 400 : 200
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Task 87: whoami.api hands out a token, like the lab's LabKey.
        let body = request.url?.path.hasSuffix("whoami.api") == true ? "{\"CSRF\":\"ui-test-token\"}" : refuses ? "{\"exception\":\"Column 'x' is unknown\"}" : "{}"
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    /// A POST's body: URLSession hands it to a protocol as a stream.
    private static func body(of request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
#endif
