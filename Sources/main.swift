import AppKit

if CommandLine.arguments.contains("--hook") {
    TerminalAgents.handleHook()
    exit(0)
}

// The program starts on the main thread, so this is safe to assume.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }   // app.delegate is a weak reference
}
