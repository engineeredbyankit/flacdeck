import os

/// Lines that go to the Mac's own log in every build, release included (Console, or
/// `log show --predicate 'subsystem == "com.engineeredbyankit.flacdeck"'`). Only for how macOS
/// starts and shows FlacDeck, which the debug log can't see on a user's Mac. Never song or
/// file names.
nonisolated enum AppLog {
    static let app = Logger(subsystem: "com.engineeredbyankit.flacdeck", category: "app")
}
