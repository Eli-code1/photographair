import Foundation

/// Text shown on a project card in the Projects list (spec §10).
public enum ProjectCardFormatter {
    /// "1 room, 2 samplers". Each count is pluralized on its own. Polish pass 2026-11-16: a comma, as in a room's
    /// row on the project screen ("Scanned, 2 samplers, 3 vents"), in place of a bullet.
    public static func subtitle(roomCount: Int, samplerCount: Int) -> String {
        "\(counted(roomCount, "room", "rooms")), \(counted(samplerCount, "sampler", "samplers"))"
    }

    public static func subtitle(for summary: ProjectSummary) -> String {
        subtitle(roomCount: summary.roomCount, samplerCount: summary.samplerCount)
    }

    static func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }
}
