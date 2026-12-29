import SwiftUI
import Network

@MainActor
final class Setup: ObservableObject {
    private unowned let player: Player
    private let network = NWPathMonitor()
    private var window: NSWindow?
    private var offline = false
    @Published var summary = "Checking connection…"
    @Published var asking = false
    @Published var blocked = false
    @Published var updateStatus = ""
    @Published var release: Release?
    private var checking = false

    init(player: Player) {
        self.player = player
        network.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.offline = path.status == .unsatisfied }
        }
        network.start(queue: .main)
    }

    deinit { network.cancel() }

    var running: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.microsoft.edgemac").isEmpty
    }
    var paired: Bool { player.bridge.pairing.token != nil }
    var online: Bool { (player.lastConnection?.timeIntervalSinceNow ?? -100) > -40 }

    func refresh() {
        let pairing = player.bridge.pairing
        if asking != pairing.isPending() || blocked != pairing.blocked {
            asking = pairing.isPending()
            blocked = pairing.blocked
            resize()
        }
        let message: String
        if let problem = player.problem { message = problem }
        else if offline { message = "Offline. Check your network." }
        else if !running { message = "Open Microsoft Edge." }
        else if asking { message = "Edge is asking to connect." }
        else if !paired { message = "Load the extension in Edge." }
        else if !online {
            message = player.lastConnection == nil ? "Check the extension in Edge." : "Reconnecting to Edge…"
        }
        else if !player.hasTab { message = "Open YouTube Music." }
        else if player.track == nil { message = "Choose a track or search below." }
        else { message = "Connected" }
        if summary != message {
            summary = message
            player.objectWillChange.send()
            if window != nil { resize() }
        }
    }

    func show() {
        refresh()
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 420), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Miniplayer Setup"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SetupView(player: player, setup: self))
            if let size = window.contentView?.fittingSize { window.setContentSize(size) }
            window.center()
            self.window = window
        }
        if let size = window?.contentView?.fittingSize { window?.setContentSize(size) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func resize() {
        DispatchQueue.main.async { [weak self] in
            if let size = self?.window?.contentView?.fittingSize { self?.window?.setContentSize(size) }
        }
    }

    func close() { window?.close() }

    func allow() {
        player.bridge.pairing.approve()
        refresh()
    }

    func decline() {
        player.bridge.pairing.decline()
        refresh()
    }

    func connectAgain() {
        player.bridge.pairing.allowRequests()
        refresh()
    }

    func openMusic() {
        guard !player.hasTab, online, let music = URL(string: "https://music.youtube.com/") else { return }
        player.openInEdge(music)
    }

    func retry() {
        if player.problem != nil {
            do { try player.bridge.start(player: player) }
            catch { player.problem = "Local connection unavailable." }
        }
        refresh()
    }

    func checkUpdates(background: Bool = false) {
        if !background { show() }
        guard !checking else { return }
        checking = true
        release = nil
        updateStatus = "Checking GitHub Releases…"
        Task {
            defer { checking = false }
            do {
                let latest = try await Release.latest()
                let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
                if latest.isNewer(than: installed) {
                    release = latest
                    updateStatus = "Miniplayer " + latest.version + " is available."
                    show()
                } else { updateStatus = "Miniplayer is up to date." }
            } catch { updateStatus = "Could not find a compatible release. Try again later." }
        }
    }

    func download() {
        guard let release, !checking else { return }
        checking = true
        updateStatus = "Downloading and verifying…"
        Task {
            defer { checking = false }
            do {
                let url = try await release.download()
                NSWorkspace.shared.activateFileViewerSelecting([url])
                updateStatus = "Verified. Replace Miniplayer in Applications after quitting."
            } catch { updateStatus = "Download or signature check failed. Try again." }
        }
    }
}

private struct SetupView: View {
    @ObservedObject var player: Player
    @ObservedObject var setup: Setup

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Connect YouTube Music").font(.title2.bold())
            Text(setup.summary).foregroundStyle(.secondary)
            HStack {
                Label("Microsoft Edge", systemImage: setup.running ? "checkmark.circle" : "circle")
                Spacer()
                Button("Open Edge") {
                    if let edge = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.edgemac") {
                        NSWorkspace.shared.openApplication(at: edge, configuration: NSWorkspace.OpenConfiguration())
                    } else { NSWorkspace.shared.open(URL(string: "https://www.microsoft.com/edge/download")!) }
                }
            }
            HStack {
                Label("Desktop Bridge", systemImage: setup.online ? "checkmark.circle" : "circle")
                Spacer()
                Button("Extensions…") {
                    if let edge = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.edgemac") {
                        NSWorkspace.shared.open([URL(string: "edge://extensions/")!], withApplicationAt: edge, configuration: NSWorkspace.OpenConfiguration())
                    }
                }
                if setup.blocked { Button("Connect again") { setup.connectAgain() } }
            }
            if setup.asking {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Allow Edge to control Miniplayer?").font(.headline)
                    Text("The Desktop Bridge extension will read what is playing and control it.").font(.callout)
                    HStack {
                        Button("Allow") { setup.allow() }.buttonStyle(.borderedProminent)
                        Button("Not Now") { setup.decline() }
                    }
                }
            } else if !setup.paired {
                Text("Load the Edge Extension folder from the build. Miniplayer asks for permission here.").font(.callout)
            }
            HStack {
                Label("YouTube Music", systemImage: player.hasTab ? "checkmark.circle" : "circle")
                Spacer()
                Button("Open Music") { setup.openMusic() }
                    .disabled(player.hasTab || !setup.online)
            }
            HStack {
                Text(player.track?.title ?? "Choose a track in Edge.").lineLimit(1)
                Spacer()
                Button(player.track?.playing == true ? "Pause" : "Play") { player.send("toggle") }
                    .disabled(player.track?.canToggle != true)
            }
            if !setup.updateStatus.isEmpty {
                Divider()
                Text(setup.updateStatus)
                if setup.release != nil { Button("Download verified app…") { setup.download() } }
            }
            Divider()
            HStack {
                Button("Check again") { setup.retry() }
                Spacer()
                Button(player.track == nil ? "Skip for now" : "Done") {
                    UserDefaults.standard.set(true, forKey: "skippedSetup")
                    setup.close()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 420).fixedSize(horizontal: false, vertical: true)
            .onChange(of: setup.asking) { setup.resize() }
            .onChange(of: setup.updateStatus) { setup.resize() }
            .onChange(of: setup.release?.version) { setup.resize() }
    }
}
