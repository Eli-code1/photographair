import Foundation

/// The lab server the client tests talk to: an example address, never the real one. The URL protocol stubs answer
/// every request, so nothing leaves the test.
enum ExampleLab {
    static let baseURL = URL(string: "https://labkey.example.org")!
    static let folderPath = "lab/projects/example/photographair"
}
