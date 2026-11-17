import Foundation

/// The first-launch ask and its row in Settings. Every line here is kept by the code: see
/// docs/PRIVACY-POLICY.md for the whole of it, and docs/SYNC.md for how.
public enum ConsentText {
    public struct Row: Equatable, Sendable {
        public let title: String
        public let text: String
    }

    public static let title = "PhotographAir Privacy Information"
    public static let intro = "PhotographAir is part of research at the David O'Connor lab, University of Wisconsin-Madison. It can send what you record to the research lab, and it's your choice. The app works the same either way."

    public static let rows = [
        Row(title: "What's sent", text: "Your room scans, the 3D model and a map of each room made from the camera's pictures, the vents and samplers you place, CO2 readings, what you type (names of projects and rooms, the site, the investigator, and notes), the pictures you've checked, the app's logs, and this iPad's name, its model, and an ID for it."),
        Row(title: "Where it goes", text: "To the lab's research database, which LabKey stores for the lab. The app sends to no one else. The lab and researchers who work with it on this research can see it, only for research: it's never made public or sold. It never asks for your location (GPS), though what you type and the pictures can show where a room is."),
        Row(title: "Pictures get checked first", text: "A picture goes only after you look at it on the room's screen. The iPad first marks the ones it thinks show people or readable text, though it can miss things, so look closely. Any you mark stay on this iPad."),
        Row(title: "When", text: "On its own, over Wi-Fi (or cellular if you turn it on), while the app is open and while the iPad charges with the app closed. Rooms already on this iPad go too."),
        Row(title: "How to stop", text: "Turn off Send to the lab in Settings, under Sync, any time. What the lab already has stays there; the full policy says who to ask about it."),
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
    public static let settingsOffFooter = "Nothing goes to the lab from this iPad. What you record while this is off stays here even after you turn it on, unless you send a room from its screen. If you turn it on, the other rooms on this iPad start going, and their pictures go once you check them. What the lab already has stays there."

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
