import SwiftUI

extension View {
    /// The owner's rule (2026-10-27, repeated 2026-11-01): a status or a read-only fact in a white row
    /// with a divider looks like an option. So it sits on the screen's background, with no white and
    /// no divider, and only real controls have white rows. It goes on the rows of a section of their
    /// own (a white row next to a clear one loses its rounded corners); a note about the rows above
    /// goes in the section's footer instead.
    func plainLine() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
