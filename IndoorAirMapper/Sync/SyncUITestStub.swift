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

    /// "rooms=1 projects=1": how many rooms had a file put, and how many project.json files were put.
    static var summary: String {
        let paths = lock.withLock { putPaths }
        let rooms = Set(paths.compactMap { path -> String? in
            guard let range = path.range(of: "/rooms/") else { return nil }
            return path[range.upperBound...].split(separator: "/").first.map(String.init)
        })
        let projects = paths.filter { $0.contains("/project/project.") }.count
        return "rooms=\(rooms.count) projects=\(projects)"
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        if request.httpMethod == "PUT", let path = request.url?.path {
            Self.lock.withLock { Self.putPaths.append(path) }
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
}
#endif
