import SwiftUI

extension Binding {
    /// A binding to the value inside an optional that can never trap.
    ///
    /// `Binding(_: Binding<Value?>)` force unwraps on every read. A form that is still on screen
    /// while its sheet is being dismissed reads its bindings once more after Cancel or Save has
    /// already set the pending value to nil, and that read crashed the app on the device
    /// (EXC_BREAKPOINT in `BindingOperations.ForceUnwrapping.get`, 2026-09-27).
    ///
    /// This binding falls back to `current`, the value the form was last drawn with, so a late
    /// read is harmless. A write after the pending value was discarded is dropped, because there
    /// is nothing left to edit.
    @MainActor
    static func pending(_ source: Binding<Value?>, current: Value) -> Binding<Value> {
        Binding(
            get: { source.wrappedValue ?? current },
            set: { newValue in
                if source.wrappedValue != nil { source.wrappedValue = newValue }
            }
        )
    }
}
