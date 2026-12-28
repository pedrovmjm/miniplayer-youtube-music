import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

final class GlobalShortcuts: ObservableObject {
    @Published private(set) var conflicts: Set<Shortcut> = []
    @Published private(set) var recording: Shortcut?
    var perform: ((Shortcut) -> Void)?
    private var registered: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var monitor: Any?
    private let preferences = Preferences.shared

    init() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x594D504C, key.id > 0,
                  Int(key.id) <= Shortcut.allCases.count else { return OSStatus(eventNotHandledErr) }
            let shortcuts = Unmanaged<GlobalShortcuts>.fromOpaque(context).takeUnretainedValue()
            shortcuts.perform?(Shortcut.allCases[Int(key.id) - 1])
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        register()
    }

    private func unregister() {
        for reference in registered { UnregisterEventHotKey(reference) }
        registered.removeAll()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    deinit {
        unregister()
        if let handler { RemoveEventHandler(handler) }
    }

    private func register() {
        unregister()
        conflicts.removeAll()
        for (index, action) in Shortcut.allCases.enumerated() {
            guard let key = preferences.bindings[action] else { continue }
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x594D504C, id: UInt32(index + 1))
            if handler != nil, RegisterEventHotKey(key.code, key.flags, id, GetApplicationEventTarget(),
                                                   0, &reference) == noErr, let reference {
                registered.append(reference)
            } else {
                conflicts.insert(action)
            }
        }
    }

    func finish() {
        recording = nil
        register()
    }

    func record(_ action: Shortcut) {
        unregister()
        recording = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == kVK_Escape { self.finish(); return nil }
            let modifiers = event.modifierFlags
            guard modifiers.contains(.command) || modifiers.contains(.control) || modifiers.contains(.option),
                  let name = event.charactersIgnoringModifiers?.uppercased(), !name.isEmpty else {
                NSSound.beep()
                return nil
            }
            var flags: UInt32 = 0
            var label = ""
            for (flag, carbon, glyph) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"),
                                          (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
                where modifiers.contains(flag) {
                flags |= UInt32(carbon)
                label += glyph
            }
            let value = BindingKey(code: UInt32(event.keyCode), flags: flags, name: label + (name == " " ? "Space" : name))
            if self.preferences.bindings.contains(where: { $0.key != action && $0.value == value }) {
                self.finish()
                self.conflicts.insert(action)
            } else {
                self.set(action, to: value)
            }
            return nil
        }
    }

    func set(_ action: Shortcut, to binding: BindingKey?) {
        preferences.bindings[action] = binding
        finish()
    }
}

struct SettingsView: View {
    @ObservedObject private var preferences = Preferences.shared
    @ObservedObject var shortcuts: GlobalShortcuts
    @ObservedObject var player: Player
    @ViewValue private var loginStatus = SMAppService.mainApp.status
    @ViewValue private var loginError: String?
    @ViewValue private var screens = NSScreen.screens

    var body: some View {
        VStack {
            TabView {
                appearance.tabItem { Label("Appearance", systemImage: "paintpalette") }
                behavior.tabItem { Label("Behavior", systemImage: "macwindow") }
                bindings.tabItem { Label("Shortcuts", systemImage: "keyboard") }
                connection.tabItem { Label("Connection", systemImage: "network") }
            }
            HStack {
                Button("Reset Preferences") {
                    preferences.reset()
                    shortcuts.finish()
                }
                Spacer()
            }.padding([.horizontal, .bottom], 16)
        }
        .frame(width: 490, height: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }
    }

    private var appearance: some View {
        Form {
            Picker("Theme", selection: $preferences.options.theme) {
                ForEach(Preferences.Theme.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }
            Toggle("Liquid Glass when supported", isOn: $preferences.options.glass)
            Toggle("Match accent to artwork", isOn: $preferences.options.artworkAccent)
            Section("Bubble") {
                Slider(value: $preferences.options.bubbleSize, in: 54...112, step: 2) {
                    Text("Diameter (\(Int(preferences.bubbleSize)) pt)")
                }
                Toggle("Show progress ring", isOn: $preferences.options.showProgress)
                Toggle("Show playback state", isOn: $preferences.options.showStatus)
                Toggle("Show quick controls on hover", isOn: $preferences.options.hover)
            }
            Section("Opacity") {
                Slider(value: $preferences.options.activeOpacity, in: 0.4...1) { Text("Active") }
                Slider(value: $preferences.options.inactiveOpacity, in: 0.25...1) { Text("Inactive") }
            }
        }.formStyle(.grouped)
    }

    private var behavior: some View {
        Form {
            Toggle("Always on top", isOn: $preferences.options.onTop)
            Toggle("Show across Spaces", isOn: $preferences.options.allSpaces)
            Toggle("Hide in full screen", isOn: $preferences.options.hideInFullScreen)
            Toggle("Expand bubble on hover", isOn: $preferences.options.expandOnHover)
            Picker("Collapse when idle", selection: $preferences.options.collapseDelay) {
                Text("Never").tag(0)
                ForEach([10, 30, 60, 120, 300], id: \.self) { seconds in
                    Text("\(seconds) seconds").tag(seconds)
                }
            }
            Picker("Preferred display", selection: $preferences.options.preferredDisplay) {
                Text("Last used").tag("")
                ForEach(screens, id: \.displayKey) { screen in
                    Text(screen.localizedName).tag(screen.displayKey)
                }
                let preferred = preferences.options.preferredDisplay
                if !preferred.isEmpty && !screens.contains(where: { $0.displayKey == preferred }) {
                    Text("Disconnected").tag(preferred)
                }
            }
            Section {
                Toggle("Launch at login", isOn: Binding(get: { loginStatus == .enabled }, set: setLogin))
                if loginStatus == .requiresApproval {
                    Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let loginError { Text(loginError).foregroundStyle(.secondary) }
            }
        }.formStyle(.grouped)
    }

    private func setLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }

    private var bindings: some View {
        Form {
            ForEach(Shortcut.allCases, id: \.self) { action in
                LabeledContent(action.rawValue) {
                    if shortcuts.conflicts.contains(action) { Text("Conflict").foregroundStyle(.red) }
                    Button(shortcuts.recording == action ? "Press keys…" : preferences.bindings[action]?.name ?? "Set") {
                        shortcuts.record(action)
                    }
                    Button("Clear") { shortcuts.set(action, to: nil) }
                }
            }
            Text("Include Control, Option or Command. Press Escape to cancel.")
                .foregroundStyle(.secondary)
            Button("Reset Shortcuts") {
                preferences.bindings = BindingKey.standard
                shortcuts.finish()
            }
        }.formStyle(.grouped)
    }

    private var connection: some View {
        Form {
            Button("Open Setup…") { player.openSetup() }
            Button("Revoke Pairing", role: .destructive) { player.revokePairing() }
            Toggle("Automatically check for updates", isOn: $player.automaticUpdates)
            Button("Check for Updates…") { player.checkUpdates() }
        }.formStyle(.grouped)
    }
}
