import AppKit
import Network
import SwiftUI

private let bridgeToken = "__BRIDGE_TOKEN__"

struct Track {
    let title: String
    let artist: String
    let artwork: URL?
    let playing: Bool
    let startedAt: Double
    let canToggle: Bool
    let canNext: Bool
    let canPrevious: Bool
    let seen = Date()
}

final class Player: ObservableObject {
    @Published var track: Track?
    @Published var problem: String?
    @Published var query = ""
    @Published private(set) var collapsed = false
    var resizePanel: ((Bool) -> Void)?

    func toggleCollapsed() {
        collapsed.toggle()
        resizePanel?(collapsed)
    }
    @Published var navigationError = false
    private var tabs: [String: Track] = [:]
    private var selected: String?
    private var connected: [String: Date] = [:]
    private var navigation: (tab: String, url: URL, sent: Date)?
    private var command: (tab: String, action: String, sent: Date)?
    private var listener: NWListener?
    private var timer: Timer?

    func start() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 43827)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.problem = "Could not open the local connection." }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: .main)
            self.receive(connection, buffer: Data())
        }
        listener.start(queue: .main)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func send(_ action: String) {
        guard let selected else { return }
        command = (selected, action, Date())
    }

    // A connected Home page may have no title or media yet.
    func navigate(_ url: URL) -> Bool {
        refresh()
        guard let target = selected ?? connected.max(by: { $0.value < $1.value })?.key else { return false }
        navigation = (target, url, Date())
        return true
    }

    private func refresh() {
        connected = connected.filter { Date().timeIntervalSince($0.value) < 6 }
        if let pending = navigation, Date().timeIntervalSince(pending.sent) >= 5 {
            navigation = nil
            navigationError = true
        }
        tabs = tabs.filter { Date().timeIntervalSince($0.value.seen) < 6 }
        // A background tab can report its old state after the new track has started.
        if let newestPlaying = tabs.filter({ $0.value.playing }).max(by: {
            if $0.value.startedAt == $1.value.startedAt {
                return (Int($0.key) ?? 0) < (Int($1.key) ?? 0)
            }
            return $0.value.startedAt < $1.value.startedAt
        }) {
            selected = newestPlaying.key
        } else if selected.flatMap({ tabs[$0] }) == nil {
            selected = tabs.max(by: { $0.value.seen < $1.value.seen })?.key
        }
        track = selected.flatMap { tabs[$0] }
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self, error == nil else { connection.cancel(); return }
            var combined = buffer
            combined.append(data ?? Data())
            guard combined.count <= 16384 else { connection.cancel(); return }
            if let end = combined.range(of: Data("\r\n\r\n".utf8)),
               let header = String(data: combined[..<end.lowerBound], encoding: .utf8) {
                let result = self.handle(header)
                let bytes = Data(result.body.utf8)
                let response = "HTTP/1.1 \(result.status)\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(response.utf8) + bytes, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            } else if done {
                connection.cancel()
            } else {
                self.receive(connection, buffer: combined)
            }
        }
    }

    private func artworkURL(_ address: String?) -> URL? {
        guard let address, let url = URL(string: address), url.scheme == "https",
              let host = url.host?.lowercased(),
              ["ytimg.com", "googleusercontent.com", "ggpht.com"].contains(where: {
                  host == $0 || host.hasSuffix("." + $0)
              })
        else { return nil }
        return url
    }

    func handle(_ header: String) -> (status: String, body: String) {
        let lines = header.components(separatedBy: "\r\n")
        guard lines.dropFirst().contains(where: { line in
            let fields = line.split(separator: ":", maxSplits: 1)
            return fields.count == 2 && fields[0].lowercased() == "x-music-bridge"
                && fields[1].trimmingCharacters(in: .whitespaces) == bridgeToken
        }) else { return ("403 Forbidden", "") }
        let request = lines[0].split(separator: " ")
        guard request.count == 3, request[0] == "GET",
              let url = URLComponents(string: request[1].replacingOccurrences(of: "+", with: "%20")), url.path == "/state"
        else { return ("404 Not Found", "") }
        var values: [String: String] = [:]
        for item in url.queryItems ?? [] { values[item.name] = item.value }
        guard let tab = values["tab"], Int(tab) != nil else { return ("400 Bad Request", "") }
        connected[tab] = Date()
        if let title = values["title"], !title.isEmpty {
            tabs[tab] = Track(title: title, artist: values["artist"] ?? "",
                              artwork: artworkURL(values["artwork"]),
                              playing: values["playing"] == "true",
                              startedAt: Double(values["startedAt"] ?? "") ?? 0,
                              canToggle: values["canToggle"] == "true",
                              canNext: values["canNext"] == "true", canPrevious: values["canPrevious"] == "true")
        } else {
            tabs[tab] = nil
        }
        refresh()
        if let pending = navigation {
            // Any heartbeat can wake the worker. Route to the selected tab, even
            // when that tab's background timer is throttled by Edge.
            navigation = nil
            let target = selected ?? pending.tab
            return ("200 OK", "navigate:" + target + ":" + pending.url.absoluteString)
        }
        if let pending = command, pending.tab == tab {
            guard selected == tab else { command = nil; return ("200 OK", "") }
            command = nil
            if Date().timeIntervalSince(pending.sent) < 5 { return ("200 OK", pending.action) }
        }
        return ("200 OK", "")
    }
}

private let expandedPanelSize = NSSize(width: 358, height: 171)
private let compactPanelSize = NSSize(width: 64, height: 64)

private struct DragSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

struct PlayerView: View {
    @ObservedObject var player: Player

    private let accent = Color(red: 1, green: 0.20, blue: 0.32)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let base = Color(red: 0.065, green: 0.065, blue: 0.075)
    private var searchText: String { player.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private let shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
    private var playing: Bool { player.track?.playing == true }
    private var artist: String {
        let value = player.track?.artist.split(separator: "•").first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.flatMap { $0.isEmpty ? nil : $0 }
            ?? player.problem ?? "Open YouTube Music in Edge."
    }

    var body: some View {
        Group {
            if player.collapsed {
                bubble
            } else if #available(macOS 26, *) {
                content
                    .background(base.opacity(0.82), in: shape)
                    .glassEffect(.regular.tint(base.opacity(0.65)), in: shape)
            } else {
                content.background(base.opacity(0.96), in: shape)
            }
        }
        .preferredColorScheme(.dark)
        .alert("Could not open Edge", isPresented: $player.navigationError) {
            Button("OK", role: .cancel) {}
        }
    }

    private var bubble: some View {
        ZStack(alignment: .bottomTrailing) {
            artwork(size: 64)
                .clipShape(Circle())
            if playing {
                signal
                    .padding(6)
                    .background(base.opacity(0.96), in: Circle())
                    .padding(3)
            }
            Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1)
        }
        .frame(width: compactPanelSize.width, height: compactPanelSize.height)
        .accessibilityHidden(true)
        .overlay { DragSurface() }
        .overlay(alignment: .topTrailing) {
            Button(action: player.toggleCollapsed) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 23, height: 23)
                    .background(base.opacity(0.96), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Expand miniplayer")
            .help("Expand")
        }
    }

    private func artwork(size: CGFloat) -> some View {
        AsyncImage(url: player.track?.artwork) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(Color(red: 0.22, green: 0.09, blue: 0.13))
                    Image(systemName: "music.note").font(.system(size: size * 0.36, weight: .medium))
                        .foregroundStyle(accent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .accessibilityHidden(true)
    }

    private var signal: some View {
        TimelineView(.animation(minimumInterval: 0.055, paused: !playing || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4) { index in
                    let peak = playing && !reduceMotion
                        ? abs(sin(time * (3 + Double(index)) + Double(index) * 0.9))
                        : [0.32, 0.76, 0.92, 0.45][index]
                    Capsule()
                        .fill(accent)
                        .frame(width: 2, height: 3 + 9 * peak)
                }
            }
            .frame(width: 15, height: 14)
        }
        .accessibilityLabel(playing ? "Playing" : "Paused")
    }

    private func openMusic(_ path: String, search: String? = nil) {
        var destination = URLComponents()
        destination.scheme = "https"
        destination.host = "music.youtube.com"
        destination.path = path
        if let search { destination.queryItems = [URLQueryItem(name: "q", value: search)] }
        guard let url = destination.url else { player.navigationError = true; return }
        if player.navigate(url) { return }
        guard let edge = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.edgemac")
        else { player.navigationError = true; return }
        NSWorkspace.shared.open([url], withApplicationAt: edge, configuration: .init()) { _, error in
            if error != nil { DispatchQueue.main.async { player.navigationError = true } }
        }
    }

    private func search() {
        guard !searchText.isEmpty else { return }
        openMusic("/search", search: searchText)
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                TextField("Search for a song or artist", text: $player.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .onSubmit(search)
                Button(action: search) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 24, height: 26)
                }
                .buttonStyle(.plain)
                .disabled(searchText.isEmpty)
                .accessibilityLabel("Search YouTube Music")
            }
            .padding(.horizontal, 10)
            .frame(height: 33)
            .background(.white.opacity(0.08), in: Capsule())
            navigationButton("Home", icon: "house") { openMusic("/") }
            navigationButton("Library", icon: "music.note.list") { openMusic("/library") }
        }
    }

    private func navigationButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 27, height: 32)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                HStack(spacing: 7) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                    Text("YouTube Music")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if player.track != nil { signal }
                }
                .overlay { DragSurface() }
                Button(action: player.toggleCollapsed) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 25, height: 22)
                }
                .buttonStyle(.plain)
                .help("Collapse")
                .accessibilityLabel("Collapse miniplayer")
            }
            HStack(alignment: .center, spacing: 10) {
                artwork(size: 45).clipShape(.rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 5) {
                    Text(player.track?.title ?? "No track")
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(2)
                    Text(artist)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                controls
            }
            navigation
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: expandedPanelSize.width, height: expandedPanelSize.height)
    }

    @ViewBuilder
    private var controls: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 5) {
                HStack(spacing: 6) {
                    previousButton
                        .glassEffect(.regular.interactive(), in: .circle)
                    toggleButton
                        .glassEffect(.regular.tint(accent.opacity(0.28)).interactive(), in: .circle)
                    nextButton
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
        } else {
            HStack(spacing: 6) {
                previousButton.background(.thinMaterial, in: Circle())
                toggleButton.background(accent.opacity(0.25), in: Circle())
                nextButton.background(.thinMaterial, in: Circle())
            }
        }
    }

    private var toggleButton: some View {
        Button { player.send("toggle") } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 39, height: 39)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(player.track?.canToggle != true)
        .accessibilityLabel(playing ? "Pause" : "Play")
    }

    private var previousButton: some View {
        Button { player.send("previous") } label: {
            Image(systemName: "backward.end.fill")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 33, height: 33)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(player.track?.canPrevious != true)
        .accessibilityLabel("Previous track")
    }

    private var nextButton: some View {
        Button { player.send("next") } label: {
            Image(systemName: "forward.end.fill")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 33, height: 33)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(player.track?.canNext != true)
        .accessibilityLabel("Next track")
    }
}

final class FloatingPlayerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class PlayerHostingView: NSHostingView<PlayerView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let player = Player()
    var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { try player.start() } catch { player.problem = "Local connection unavailable." }
        let window = FloatingPlayerPanel(contentRect: NSRect(origin: .zero, size: expandedPanelSize),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "YouTube Music"
        window.isOpaque = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = PlayerHostingView(rootView: PlayerView(player: player))
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        if let rect = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: rect.maxX - 382, y: rect.maxY - 185))
        }
        player.resizePanel = { [weak window] collapsed in
            guard let window else { return }
            let size = collapsed ? compactPanelSize : expandedPanelSize
            let old = window.frame
            let available = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? old
            let x = max(available.minX, min(old.maxX - size.width, available.maxX - size.width))
            let y = max(available.minY, min(old.maxY - size.height, available.maxY - size.height))
            window.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        }
        self.window = window
        window.orderFrontRegardless()
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Miniplayer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = appMenu
        menu.addItem(item)
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Cut", "cut:", "x"),
            ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"),
            ("Select All", "selectAll:", "a")
        ] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window?.orderFrontRegardless()
        return true
    }
}

#if PLAYBACK_TESTS
runPlaybackTests()
#else
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
#endif
