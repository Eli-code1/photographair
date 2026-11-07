import SwiftUI

/// Build 83 (the owner: "it should be consistent"): the pages that are only text to read (Acknowledgements, the
/// privacy policy, Release Notes) look alike: the grey of the Settings pages they open from, a large title, and
/// one readable column in the middle of the iPad.
enum ReadingPage {
    /// The readable column on the iPad.
    static let columnMaxWidth: CGFloat = 640
    /// Space around the column, and between its blocks.
    static let padding: CGFloat = 24
    static let spacing: CGFloat = 12
}

extension View {
    /// The page's grey background, behind a ScrollView or a List.
    func readingPageBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
    }

    /// The readable column, centered.
    func readingPageColumn() -> some View {
        frame(maxWidth: ReadingPage.columnMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}
