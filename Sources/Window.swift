import AppKit
import Carbon.HIToolbox
import SwiftUI
import Combine
import ServiceManagement

extension NSScreen {
    var displayKey: String {
        guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

struct DragSurface: NSViewRepresentable {
    var onClick: (() -> Void)?
    var onScroll: ((Double) -> Void)?
    var menu: (() -> NSMenu)?

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) { view.surface = self }

    final class DragView: NSView {
        var surface = DragSurface()
        private var start: NSPoint?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            start = NSEvent.mouseLocation
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let window = window as? FloatingPlayerPanel else { return }
            let point = NSEvent.mouseLocation
            guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
            self.start = nil
            window.dragging = true
            window.performDrag(with: event)
        }

        override func mouseUp(with event: NSEvent) {
            defer { start = nil }
            guard start != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            surface.onClick?()
        }

        override func rightMouseDown(with event: NSEvent) {
            if let menu = surface.menu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            else { super.rightMouseDown(with: event) }
        }

        override func scrollWheel(with event: NSEvent) {
            guard let adjust = surface.onScroll, start == nil, event.momentumPhase.isEmpty,
                  event.scrollingDeltaY != 0 else { return }
            // Trackpads report points, many times per gesture; a wheel notch is one 5% step.
            adjust(event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.002
                   : event.scrollingDeltaY > 0 ? 0.05 : -0.05)
        }
    }
}

final class FloatingPlayerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { 0.14 }
    var searchKey: ((Int) -> Bool)?
    var moveBubble: ((CGFloat, CGFloat) -> Void)?
    var dragging = false
    var lastInteraction = Date()

    override func sendEvent(_ event: NSEvent) {
        lastInteraction = Date()
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.type == .keyDown, flags.isEmpty,
           let editor = firstResponder as? NSTextView, !editor.hasMarkedText(),
           searchKey?(Int(event.keyCode)) == true { return }
        // A focused text field keeps Option-Arrows for moving by word.
        if event.type == .keyDown, flags == .option, !(firstResponder is NSTextView), let moveBubble {
            switch Int(event.keyCode) {
            case kVK_LeftArrow: moveBubble(-24, 0); return
            case kVK_RightArrow: moveBubble(24, 0); return
            case kVK_UpArrow: moveBubble(0, 24); return
            case kVK_DownArrow: moveBubble(0, -24); return
            default: break
            }
        }
        super.sendEvent(event)
    }
}

final class PlayerHostingView: NSHostingView<PlayerView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let player = Player()
    private let preferences = Preferences.shared
    private let shortcuts = GlobalShortcuts()
    private let panel = FloatingPlayerPanel(contentRect: NSRect(origin: .zero, size: miniPanelSize),
                                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var settings: NSWindow?
    private var item: NSStatusItem?
    private var changes: AnyCancellable?
    private var clock: Timer?
    private var sleep = SleepCountdown()
    private var previous = Preferences.Options()
    private var anchor: Placement?
    private var currentDisplay = ""
    private var lastMode: PlayerMode?
    private var hoverStarted: Date?
    private var inside = false
    private var visible = true
    private var menuDepth = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundle = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains(where: {
               $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
           }) {
            NSApp.terminate(nil)
            return
        }
        do { try player.start() } catch { player.problem = "Local connection unavailable." }
        configurePanel()
        installMenus()
        shortcuts.perform = { [weak self] action in self?.handle(action) }
        previous = preferences.options
        applyOptions()
        restore()
        panel.orderFrontRegardless()
        player.bridge.onConnectionRequest = { [weak player] in player?.openSetup() }
        if player.bridge.pairing.token == nil && !UserDefaults.standard.bool(forKey: "skippedSetup")
            && SMAppService.mainApp.status != .enabled {
            player.openSetup()
        }
        if player.automaticUpdates { player.setup.checkUpdates(background: true) }
        changes = preferences.$options.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.applyOptions()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(menuOpened),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuClosed),
                                               name: NSMenu.didEndTrackingNotification, object: nil)
        let timer = Timer(timeInterval: 0.2, target: self, selector: #selector(tick),
                          userInfo: nil, repeats: true)
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    private func configurePanel() {
        panel.title = "YouTube Music"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.contentView = PlayerHostingView(rootView: PlayerView(player: player, results: player.results))
        player.resizePanel = { [weak self] in self?.resize() }
        player.leavePanel = { [weak panel] in
            // Return keyboard focus to the foreground app without activating our own.
            panel?.orderOut(nil)
            panel?.orderFrontRegardless()
        }
        player.openSettings = { [weak self] in self?.showSettings() }
        player.movePanel = { [weak self] dx, dy in
            guard let self, let bounds = panel.screen?.visibleFrame else { return }
            let moved = panel.frame.offsetBy(dx: dx, dy: dy)
            panel.setFrameOrigin(Placement.clamp(moved, to: bounds).origin)
            remember()
        }
        panel.searchKey = { [weak self] key in
            guard let self, player.mode != .bubble, player.results.height > 0 else { return false }
            switch key {
            case kVK_DownArrow: player.results.move(1)
            case kVK_UpArrow: player.results.move(-1)
            case kVK_Escape:
                player.results.dismiss()
                player.focusRequest += 1
            default: return false
            }
            return true
        }
        panel.moveBubble = { [weak self] x, y in self?.player.movePanel?(x, y) }
    }

    private func applyOptions() {
        let options = preferences.options
        panel.level = options.onTop ? .floating : .normal
        var behavior: NSWindow.CollectionBehavior = [.stationary, .ignoresCycle]
        if options.allSpaces { behavior.insert(.canJoinAllSpaces) }
        behavior.insert(options.hideInFullScreen ? .fullScreenNone : .fullScreenAuxiliary)
        panel.collectionBehavior = behavior
        switch preferences.theme {
        case .system: panel.appearance = nil
        case .light: panel.appearance = NSAppearance(named: .aqua)
        case .dark: panel.appearance = NSAppearance(named: .darkAqua)
        }
        panel.lastInteraction = Date()
        if previous.preferredDisplay != options.preferredDisplay {
            restore()
        } else if previous.bubbleSize != options.bubbleSize {
            resize()
        }
        previous = options
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { restore() }

    private func restore() {
        let screens = NSScreen.screens
        let key = preferences.options.preferredDisplay
        let target = key.isEmpty ? preferences.lastDisplay : key
        guard let screen = screens.first(where: { $0.displayKey == target }) ?? NSScreen.main else { return }
        currentDisplay = screen.displayKey
        let bounds = screen.visibleFrame
        if let placement = preferences.placements[currentDisplay] ?? preferences.placements[target] {
            anchor = placement
            preferences.options.bubbleSize = placement.bubbleSize
            player.mode = placement.mode
        } else {
            let size = player.panelSize
            let frame = CGRect(x: bounds.maxX - size.width - 24, y: bounds.maxY - size.height - 14,
                               width: size.width, height: size.height)
            anchor = Placement(mode: player.mode, frame: frame, visibleFrame: bounds, bubbleSize: preferences.bubbleSize)
        }
        lastMode = player.mode
        if let anchor { panel.setFrame(anchor.restore(size: player.panelSize, in: bounds), display: true) }
    }

    private func remember() {
        guard let screen = panel.screen else { return }
        currentDisplay = screen.displayKey
        let placement = Placement(mode: player.mode, frame: panel.frame, visibleFrame: screen.visibleFrame,
                                  bubbleSize: preferences.bubbleSize)
        anchor = placement
        preferences.remember(placement, display: currentDisplay)
    }

    private func resize() {
        guard let screen = panel.screen, let anchor else { return }
        let target = anchor.restore(size: player.panelSize, in: screen.visibleFrame)
        let changed = lastMode != player.mode
        lastMode = player.mode
        if changed {
            panel.lastInteraction = Date()
            hoverStarted = nil
        }
        let animate = changed && panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(target, display: true, animate: animate)
        // Keep the user's original anchor through transient filtering and mode changes.
        if changed || anchor.bubbleSize != preferences.bubbleSize {
            let saved = Placement(mode: player.mode, frame: anchor.frame,
                                  visibleFrame: anchor.visibleFrame, bubbleSize: preferences.bubbleSize)
            self.anchor = saved
            preferences.remember(saved, display: currentDisplay)
        }
    }

    @objc private func menuOpened() { menuDepth += 1 }
    @objc private func menuClosed() {
        menuDepth = max(0, menuDepth - 1)
        panel.lastInteraction = Date()
    }

    @objc private func tick() {
        if sleep.tick(playing: player.track?.playing) { player.send("pause") }
        if panel.dragging {
            guard NSEvent.pressedMouseButtons & 1 == 0, let screen = panel.screen else { return }
            panel.dragging = false
            panel.setFrameOrigin(Placement.clamp(panel.frame, to: screen.visibleFrame, snap: 14).origin)
            remember()
            panel.lastInteraction = Date()
        }
        guard panel.isVisible, menuDepth == 0 else { return }
        let now = Date()
        let options = preferences.options
        let over = panel.frame.contains(NSEvent.mouseLocation)
        if over != inside {
            inside = over
            hoverStarted = over && player.mode == .bubble ? now : nil
        }
        panel.alphaValue = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 :
            (over || panel.isKeyWindow ? options.activeOpacity : options.inactiveOpacity)
        guard NSEvent.pressedMouseButtons == 0, panel.attachedSheet == nil,
              !panel.isKeyWindow || !(panel.firstResponder is NSTextView) else {
            panel.lastInteraction = now
            return
        }
        if let hoverStarted, options.expandOnHover, player.mode == .bubble,
           now.timeIntervalSince(hoverStarted) >= 0.5 {
            self.hoverStarted = nil
            player.setMode(.mini)
        }
        if !over, options.collapseDelay > 0, player.mode != .bubble,
           now.timeIntervalSince(panel.lastInteraction) >= Double(options.collapseDelay) {
            player.setMode(.bubble)
        }
    }

    private func handle(_ action: Shortcut) {
        panel.lastInteraction = Date()
        switch action {
        case .show: toggleVisibility()
        case .focus: focusPanel()
        case .expand: show(); player.toggleCollapsed()
        case .search:
            if player.mode == .bubble { player.setMode(.mini) }
            focusPanel()
        case .like:
            if player.track?.liked != nil { player.send("like") }
        case .volume: show(); player.requestVolume()
        case .queue: show(); player.requestQueue()
        case .playPause, .next, .previous:
            if let command = action.playbackCommand { player.send(command) }
        }
    }

    private func show() {
        visible = true
        panel.lastInteraction = Date()
        panel.orderFrontRegardless()
    }

    @objc private func toggleVisibility() {
        if visible {
            visible = false
            panel.orderOut(nil)
        } else { show() }
    }

    private func focusPanel() {
        show()
        panel.makeKeyAndOrderFront(nil)
        player.focusRequest += 1
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        focusPanel()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        clock?.invalidate()
        if panel.dragging { remember() }
    }

    @objc func showSettings() {
        if settings == nil {
            let view = SettingsView(shortcuts: shortcuts, player: player)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Miniplayer Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        shortcuts.finish()
    }

    @objc private func startTimer(_ sender: NSMenuItem) { sleep.start(minutes: sender.tag) }
    @objc private func cancelTimer() { sleep.cancel() }
    @objc private func setup() { player.openSetup() }
    @objc private func updates() { player.checkUpdates() }

    private func installMenus() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: "Miniplayer")
        status.menu = NSMenu()
        status.menu?.delegate = self
        item = status
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Quit Miniplayer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let root = NSMenuItem()
        root.submenu = appMenu
        menu.addItem(root)
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                     ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ selector: Selector) {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: "").target = self
        }
        add(visible ? "Hide Player" : "Show Player", #selector(toggleVisibility))
        let timer = NSMenuItem(title: "Sleep Timer", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        if let end = sleep.end {
            timer.title = "Sleep Timer · \(end.formatted(date: .omitted, time: .standard))"
            choices.addItem(withTitle: "Cancel Timer", action: #selector(cancelTimer), keyEquivalent: "").target = self
            choices.addItem(.separator())
        }
        for minutes in [5, 15, 30, 45, 60, 90] {
            let choice = choices.addItem(withTitle: "\(minutes) minutes", action: #selector(startTimer), keyEquivalent: "")
            choice.target = self
            choice.tag = minutes
        }
        timer.submenu = choices
        menu.addItem(timer)
        menu.addItem(.separator())
        add("Settings…", #selector(showSettings))
        add("Setup…", #selector(setup))
        add("Check for Updates…", #selector(updates))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Miniplayer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
}
