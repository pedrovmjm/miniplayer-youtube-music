import AppKit

#if PLAYBACK_TESTS
MainActor.assumeIsolated { runPlaybackTests() }
#else
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
#endif
