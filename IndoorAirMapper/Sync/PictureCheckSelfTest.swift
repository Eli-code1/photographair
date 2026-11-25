#if DEBUG
import IndoorAirMapperCore
import SwiftUI

/// Task 94 (code audit TEST-1): `-pictureCheckSelfTest <folder> <name,name>` (debug builds only) runs the real people
/// check (the shipped RF-DETR model) and the real text check (Vision) on the named pictures of the folder and shows what they found, one
/// line per picture: "person.jpg: people=held text=0". The UI test `PictureCheckSelfTestUITests` hands it the committed
/// pictures and reads the lines, so the checks that guard every upload are run by a test, not only stand-ins.
enum PictureCheckSelfTest {
    static let launchArgument = "-pictureCheckSelfTest"

    static var folder: URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: launchArgument), index + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    /// The pictures to look at, by name ("wall.jpg,sign.jpg"), after the folder.
    static var names: [String] {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: launchArgument), index + 2 < arguments.count else { return [] }
        return arguments[index + 2].split(separator: ",").map(String.init)
    }

    /// One line for a picture, from what the two checks answered (nil: the check couldn't answer).
    static func line(name: String, people: Bool?, textBoxes: Int?) -> String {
        let peopleWord = people.map { $0 ? "held" : "clear" } ?? "failed"
        let textWord = textBoxes.map(String.init) ?? "failed"
        return "\(name): people=\(peopleWord) text=\(textWord)"
    }
}

struct PictureCheckSelfTestGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let folder = PictureCheckSelfTest.folder {
            PictureCheckSelfTestView(folder: folder)
        } else {
            content()
        }
    }
}

private struct PictureCheckSelfTestView: View {
    let folder: URL
    @State private var lines: [(name: String, text: String)] = []
    @State private var done = false

    var body: some View {
        List {
            ForEach(lines, id: \.name) { line in
                Text(line.text).accessibilityIdentifier("pictureCheck.\(line.name)")
            }
            if done {
                Text("done").accessibilityIdentifier("pictureCheck.done")
            } else {
                ProgressView()
            }
        }
        .task {
            PersonDetectorModel.shared.prepare()
            for name in PictureCheckSelfTest.names {
                let url = folder.appendingPathComponent(name)
                let people = try? await SyncRFDETRPeopleCheck().showsPeople(imageAt: url)
                let text = try? await SyncVisionTextCheck().textBoxCount(imageAt: url)
                let line = PictureCheckSelfTest.line(name: name, people: people, textBoxes: text)
                AppLog.record("sync", "picture check self test \(line)")
                lines.append((name, line))
            }
            done = true
        }
    }
}
#endif
