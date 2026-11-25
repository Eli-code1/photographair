import Foundation

/// Which kind of build this is, for the rules in the package that take it as a value (audit APP-5: a TestFlight build,
/// which is a release build, reads no test launch argument).
enum AppBuild {
    static let isDebug: Bool = {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }()
}
