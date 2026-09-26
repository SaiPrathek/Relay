import AppKit

// Relay is a regular app: Dock icon, menu bar and ⌘Q, with its floating toolbar.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
