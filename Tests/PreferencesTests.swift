import AppKit

@main
struct PreferencesTests {
    static func main() {
        testPlacement()
        testCountdown()
        testPersistence()
        testAccent()
        print("PASS: snapping, anchors, display changes, timer expiry, preferences, reset and artwork contrast")
    }

    static func testPlacement() {
        let screen = CGRect(x: -1440, y: 25, width: 1440, height: 850)
        let near = CGRect(x: -1432, y: 36, width: 64, height: 64)
        let corner = Placement.clamp(near, to: screen, snap: 14)
        precondition(corner.origin == screen.origin)
        let pulled = corner.offsetBy(dx: 24, dy: 24)
        precondition(Placement.clamp(pulled, to: screen, snap: 14) == pulled)
        precondition(Placement.clamp(near, to: screen) == near, "Keyboard moves should not snap")
        let first = Placement(mode: .bubble, frame: corner, visibleFrame: screen, bubbleSize: 64)
        let larger = first.restore(size: expandedPanelSize, in: screen)
        precondition(larger.origin == corner.origin)
        let top = CGRect(x: screen.maxX - 64, y: screen.maxY - 64, width: 64, height: 64)
        let other = Placement(mode: .bubble, frame: top, visibleFrame: screen, bubbleSize: 64)
        let replacement = CGRect(x: 0, y: 0, width: 1000, height: 720)
        let moved = other.restore(size: miniPanelSize, in: replacement)
        precondition(moved.maxX == replacement.maxX && moved.maxY == replacement.maxY)
        let small = CGRect(x: 1, y: 1, width: 320, height: 480)
        precondition(other.restore(size: expandedPanelSize, in: small) == small)
        let oversized = CGRect(x: 500, y: 600, width: 800, height: 700)
        precondition(Placement.clamp(oversized, to: small) == small)
    }

    static func testAccent() {
        let suite = "accent-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        let original = prefs.accent
        func apply(_ color: NSColor) {
            let image = NSImage(size: CGSize(width: 8, height: 8), flipped: false) { bounds in
                color.setFill()
                bounds.fill()
                return true
            }
            prefs.updateAccent(image)
        }
        apply(.red)
        precondition(prefs.accent == original, "Fixed accent should ignore covers")
        prefs.options.artworkAccent = true
        precondition(prefs.accent != original)
        prefs.updateAccent(nil)
        precondition(prefs.accent == original)
        for color in [NSColor.white, .black, .clear] {
            apply(color)
            precondition(prefs.accent == original)
        }
    }

    static func testCountdown() {
        var timer = SleepCountdown()
        let now = Date(timeIntervalSince1970: 300)
        timer.start(minutes: 1, now: now)
        precondition(!timer.tick(now: now.addingTimeInterval(59), playing: true))
        precondition(timer.tick(now: now.addingTimeInterval(60), playing: true))
        precondition(!timer.tick(now: now.addingTimeInterval(61), playing: true))
        for active: Bool? in [nil, false] {
            timer.start(minutes: 1, now: now)
            precondition(!timer.tick(now: now.addingTimeInterval(61), playing: active))
            precondition(timer.end == nil)
        }
        timer.start(minutes: 1, now: now)
        timer.cancel()
        precondition(!timer.tick(now: now.addingTimeInterval(61), playing: true))
    }

    static func testPersistence() {
        let suite = "miniplayer-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        prefs.options.theme = .light
        prefs.options.preferredDisplay = "external"
        prefs.bindings[.focus] = nil
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 850)
        for (display, mode, size) in [("external", PlayerMode.expanded, expandedPanelSize),
                                      ("internal", PlayerMode.mini, miniPanelSize)] {
            prefs.remember(Placement(mode: mode, frame: CGRect(origin: .zero, size: size),
                                     visibleFrame: bounds, bubbleSize: 80), display: display)
        }
        let restored = Preferences(defaults: defaults)
        precondition(restored.theme == .light && restored.bindings.isEmpty)
        precondition(restored.options.preferredDisplay == "external" && restored.lastDisplay == "internal")
        precondition(restored.placements["external"]?.mode == .expanded)
        precondition(restored.placements["internal"]?.frame.size == miniPanelSize)
        restored.reset()
        let reset = Preferences(defaults: defaults)
        precondition(reset.bindings == BindingKey.standard && reset.theme == .dark)
        precondition(reset.placements.isEmpty && reset.lastDisplay.isEmpty)
    }
}
