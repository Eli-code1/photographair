import Foundation

/// The first-launch ask and its row in Settings. Every line here is kept by the code: see
/// docs/PRIVACY-POLICY.md for the whole of it, and docs/SYNC.md for how.
public enum ConsentText {
    public struct Row: Equatable, Sendable {
        public let title: String
        public let text: String
    }

    public static let title = "PhotographAir Privacy Information"
    /// The owner, 2026-11-18: "works the same whether or not you send data", lists in parallel, "uploaded" and
    /// "approve" for pictures, no line about rooms already on the iPad, and deletion pointed at the policy.
    public static let intro = "PhotographAir is part of research at the David O'Connor lab, University of Wisconsin-Madison. It can send what you record to the research lab, and it's your choice. The app works the same whether or not you send data to the lab."

    /// Task b109 (the owner, 2026-11-18): the iPad's location is saved with each room scanned and goes with the room.
    public static let rows = [
        Row(title: "What's sent", text: "Your room scans, the 3D model and a map of each room made from the camera's pictures, the iPad's location when you scan a room, vents, samplers, CO2 readings, what you type (names of projects and rooms, the site, and notes), the pictures you approve, the app's logs, and this iPad's model and ID."),
        // Task 146 (2026-11-30): the screen says the database is in the United States, for people in other countries.
        // Task 90 (the owner, 2026-11-24: "Use Apple's lookup"): each room's street and town come from Apple Maps.
        Row(title: "Where it goes", text: "To the lab's research database, which LabKey stores for the lab in the United States. The lab and the researchers who work with it can see it for research, but it's never made public or sold. Services that work for the lab help store or process the data. The iPad's location is saved with each room you scan, so the lab can link rooms to the building they're in. To show each room's street and town, the iPad sends the room's location to Apple Maps once, even when you don't send to the lab."),
        Row(title: "How the lab uses it", text: "To study indoor air, improve the app and its vent finder, and fix problems."),
        Row(title: "Sensor reading history", text: "When you first set up a sensor, the app can also upload readings already saved on it, including readings from other rooms."),
        Row(title: "Pictures reviewed before upload", text: "A picture uploads to LabKey only after you approve it on the room's screen. The iPad first marks the ones it thinks show people or readable text, but it can miss things, so look closely. Any you mark to stay on this iPad aren't uploaded."),
        Row(title: "When", text: "Uploads happen on their own over Wi-Fi (or cellular if you turn it on) while the app is open, and while the iPad charges with the app closed."),
        Row(title: "How to stop", text: "Turn off Send to the lab in Settings, under Sync, any time. Turning it off doesn't delete what the lab already has; to ask for that, see the full privacy policy."),
    ]

    public static let agreeButton = "Agree and Send"
    public static let declineButton = "Continue Without Sending"
    public static let policyLink = "Read the Full Privacy Policy"
    public static let policyDone = "Done"
    public static let policyUnreadable = "The policy couldn't be opened in this build."

    /// The row in Settings, About.
    public static let policyRow = "Privacy policy"
    /// The switch in Settings, Sync.
    public static let settingsSwitch = "Send to the lab"
    /// Task b85a: what's recorded while this is off stays on the iPad for good.
    /// Polish pass 2026-11-16: four plain sentences, same facts (it read "stays here, also after you turn it on").
    public static let settingsOffFooter = "Nothing goes to the lab from this iPad. What you record while this is off stays here even after you turn it on, unless you send a room from its screen. If you turn it on, the other rooms on this iPad start uploading to LabKey. Their pictures upload after you approve them. What the lab already has stays there."

    /// Every text of the screen, for the table of `AppMessage`.
    public static var allTexts: [String] {
        [title, intro, agreeButton, declineButton, policyLink, policyDone, policyUnreadable] + rows.flatMap { [$0.title, $0.text] }
    }

    public static var settingsTexts: [String] {
        [policyRow, settingsSwitch, settingsOffFooter]
    }
}

/// The policy's text, in the small part of Markdown it's written in, as blocks for its screen:
/// a title, headings, paragraphs, bullets and table rows. A line starting "DRAFT" or "[OWNER:"
/// stands out, so nobody takes an open line for a fact.
public enum PrivacyPolicyDocument {
    public enum Block: Equatable, Sendable {
        case title(String), heading(String), paragraph(String), bullet(String), tableRow([String]), marked(String)
    }

    public static func blocks(of text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        func endParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                endParagraph()
            } else if line.hasPrefix("## ") {
                endParagraph()
                blocks.append(.heading(String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                endParagraph()
                blocks.append(.title(String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") {
                endParagraph()
                blocks.append(.bullet(String(line.dropFirst(2))))
            } else if line.hasPrefix("|") {
                endParagraph()
                let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                let isRule = cells.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0 == "-" || $0 == ":" } }
                if !isRule { blocks.append(.tableRow(cells)) }
            } else if line.hasPrefix("DRAFT") || line.hasPrefix("[OWNER:") {
                endParagraph()
                blocks.append(.marked(line))
            } else {
                paragraph.append(line)
            }
        }
        endParagraph()
        return blocks
    }
}
