import Foundation

/// What Settings shows under Acknowledgements: the CAiMIRA port and its license, and the trademarks. Task
/// b104: the sections of Apple's MobileCLIP model and code went with the model (docs/MOBILECLIP.md).
public enum AcknowledgementsText {
    public static let title = "Acknowledgements"
    /// Task 84a: the attribution for the Apache License, Version 2.0 (docs/CAIMIRA.md). Task b100: CERN's own
    /// copyright line, word for word, and that the port was changed (Apache 4(b)). CAiMIRA 4.19.0 has no NOTICE file.
    public static let caimiraSection = "CAiMIRA airborne risk model"
    public static let caimiraNotice = "The airborne infection risk model in \(AppIdentity.screenName) is a Swift port of CAiMIRA (CERN Airborne Model for Indoor Risk Assessment), version 4.19.0, changed in a few places. © Copyright 2020 CERN. All rights not expressly granted are reserved. Licensed under the Apache License, Version 2.0 (below)."
    /// The license file in the app: CERN's own LICENSE of 4.19.0, then the full Apache License 2.0 text.
    public static let caimiraLicenseFile = "CAiMIRA-LICENSE"
    public static let caimiraUse = "\(AppIdentity.screenName) changed it in a few places, so its answers aren't CERN's: the fresh air fit starts from your first reading, and the app gives no number when the readings can't support one. The rest was checked against CAiMIRA's own results."
    /// Build 87: the owners of the other companies' names the screens use, as each owner asks them
    /// written (Apple's trademark list; SAF Tehnika's US registration of ARANET), and that the app has
    /// no tie to them. Plain names only: the app shows no one's logo.
    public static let trademarksSection = "Trademarks"
    public static let trademarksNotice = "Apple, iPad, iPad Pro, iPhone, Mac, Swift and TestFlight are trademarks of Apple Inc., registered in the U.S. and other countries and regions. App Store is a service mark of Apple Inc., registered in the U.S. and other countries and regions. Apple Intelligence is a trademark of Apple Inc. Aranet and Aranet4 are trademarks of SAF Tehnika JSC. The Bluetooth word mark is a registered trademark owned by Bluetooth SIG, Inc. Wi-Fi is a registered trademark of Wi-Fi Alliance. LabKey is a trademark of LabKey Corporation. Other names belong to their owners."
    public static let trademarksUse = "\(AppIdentity.screenName) isn't made, endorsed or sponsored by any of these companies or by CERN. It names them only to say what it works with or what it's built on."
    /// The owner, 2026-11-18: the license file is wrapped at 80 columns for a terminal, so on a screen each line broke
    /// in two. The screen shows it as paragraphs: blank lines part them, and the lines of one paragraph join with a space.
    public static func paragraphs(of text: String) -> [String] {
        var paragraphs: [String] = []
        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !lines.isEmpty { paragraphs.append(lines.joined(separator: " ")) }
                lines = []
            } else {
                lines.append(line)
            }
        }
        if !lines.isEmpty { paragraphs.append(lines.joined(separator: " ")) }
        return paragraphs
    }

    /// When a license file is missing from the app, which a correct build never is.
    public static let licenseUnreadable = "The license text didn't open in this copy of the app. Reinstall the app to see it."
}
