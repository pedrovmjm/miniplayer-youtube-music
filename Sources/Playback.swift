import AppKit
import SwiftUI

struct QueueEntry: Decodable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let artwork: URL?
    let duration: Double?
    let current: Bool
}

struct LyricLine: Decodable {
    let time: Double?
    let text: String
}

func artworkURL(_ url: URL?) -> URL? {
    guard let url, url.scheme == "https", let host = url.host?.lowercased(),
          ["ytimg.com", "googleusercontent.com", "ggpht.com"].contains(where: {
              host == $0 || host.hasSuffix("." + $0)
          }) else { return nil }
    return url
}

struct Track {
    let videoID, title, artist: String
    let artistID, albumID, albumTitle: String?
    let artwork: URL?
    var playing: Bool
    let startedAt: Double
    let canToggle, canNext, canPrevious, canSeek, muted, canRadio: Bool
    var position: Double
    let duration: Double
    let volume: Double?
    var liked: Bool?
    let shuffle: Bool?
    let repeatMode: String?
    let queue: [QueueEntry]
    let lyrics: [LyricLine]
    var seen = Date()

    init(_ state: PlayerReport) {
        videoID = state.videoID ?? ""
        title = state.title ?? ""
        artist = state.artist ?? ""
        artistID = state.artistID
        albumID = state.albumID
        albumTitle = state.albumTitle
        artwork = artworkURL(state.artwork.flatMap(URL.init(string:)))
        playing = state.playing == true
        startedAt = state.startedAt ?? 0
        canToggle = state.canToggle == true
        canNext = state.canNext == true
        canPrevious = state.canPrevious == true
        duration = max(0, state.duration ?? 0)
        position = min(duration, max(0, state.position ?? 0))
        canSeek = state.canSeek == true && duration > 0
        volume = state.canVolume == true ? state.volume.map { min(1, max(0, $0)) } : nil
        muted = state.muted == true
        canRadio = state.canRadio == true
        liked = state.liked
        shuffle = state.shuffle
        repeatMode = state.repeatMode
        queue = state.queue ?? []
        lyrics = state.lyrics ?? []
    }

    func elapsed(at date: Date) -> Double {
        let delta = playing ? max(0, date.timeIntervalSince(seen)) : 0
        return min(duration, position + delta)
    }

    func lyricIndex(at date: Date) -> Int? {
        let moment = elapsed(at: date)
        return lyrics.lastIndex { ($0.time ?? .infinity) <= moment }
    }
}

enum DetailPage: String, CaseIterable { case queue = "Up Next", lyrics = "Lyrics" }

@MainActor
final class Player: ObservableObject {
    @Published var track: Track?
    @Published var problem: String?
    @Published var query = ""
    @Published var focusRequest = 0
    @Published var mode: PlayerMode = .mini
    @Published var page: DetailPage = .queue
    @Published var navigationError = false
    @Published var volumeOpen = false
    @Published var automaticUpdates = UserDefaults.standard.bool(forKey: "automaticUpdates") {
        didSet { UserDefaults.standard.set(automaticUpdates, forKey: "automaticUpdates") }
    }
    var leavePanel: (() -> Void)?
    var movePanel: ((CGFloat, CGFloat) -> Void)?
    var resizePanel: (() -> Void)?
    var openSettings: (() -> Void)?
    let results: SearchResults
    let bridge: Bridge

    init(bridge: Bridge? = nil, results: SearchResults? = nil) {
        self.results = results ?? SearchResults()
        self.bridge = bridge ?? Bridge()
    }
    lazy var setup = Setup(player: self)
    private var tabs: [String: Track] = [:]
    private var selected: String?
    private var connected: [String: Date] = [:]
    private var navigation: (tab: String, url: URL, sent: Date)?
    private struct Command {
        let tab: String
        let video: String?
        let action: String
        let sent = Date()
    }
    private var commands: [Command] = []
    private var requestedVolume: (level: Double, sent: Date)?
    private var expectedLike: (video: String, liked: Bool, until: Date)?
    private var expectedPlaying: (video: String, playing: Bool, position: Double, at: Date)?
    private var timer: Timer?
    private var openingMusicUntil = Date.distantPast
    var lastConnection: Date?
    /// Covers a few missed report requests. Closed tabs are removed as soon as Edge reports them.
    private static let tabLifetime: TimeInterval = 10
    var hasTab: Bool { !connected.isEmpty }

    var panelSize: NSSize {
        if mode == .bubble { return compactPanelSize }
        var size = mode == .mini ? miniPanelSize : expandedPanelSize
        if results.height > 0 { size.height = miniPanelSize.height + (mode == .expanded ? 40 : 0) + results.height + 13 }
        return size
    }

    func setMode(_ mode: PlayerMode) {
        guard self.mode != mode else { return }
        volumeOpen = false
        self.mode = mode
        resizePanel?()
    }

    func toggleCollapsed() { setMode(mode == .bubble ? .mini : .bubble) }
    func requestQueue() {
        if results.height > 0 { results.dismiss() }
        page = .queue
        setMode(.expanded)
        resizePanel?()
    }
    func requestVolume() { if mode == .bubble { setMode(.mini) }; volumeOpen = true }
    func adjustVolume(_ delta: Double) {
        guard let level = track?.volume else { return }
        // Edge reports the old level for a moment after taking a command; build on what was last asked.
        let recent = requestedVolume.flatMap { Date().timeIntervalSince($0.sent) < 1 ? $0.level : nil }
        send("volume:" + String(min(1, max(0, (pendingVolume ?? recent ?? level) + delta))))
    }
    var pendingVolume: Double? {
        guard let pending = commands.last(where: { $0.action.hasPrefix("volume:") }) else { return nil }
        return Double(pending.action.dropFirst(7))
    }

    func start() throws {
        results.send = { [weak self] in self?.send($0) }
        results.open = { [weak self] in self?.openInEdge($0) }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        try bridge.start(player: self)
    }

    func send(_ action: String) {
        if action.hasPrefix("play:"), selected == nil && latest == nil,
           action.range(of: #"^play:[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil {
            openInEdge(URL(string: "https://music.youtube.com/watch?v=" + action.dropFirst(5))!)
            return
        }
        let catalog = action.hasPrefix("catalog:") || action.hasPrefix("play:") || action.hasPrefix("radio:")
        guard let target = selected ?? (catalog ? latest : nil) else { return }
        let command = action == "like" ? "like:" + (track?.videoID ?? "") : action
        if command.hasPrefix("volume:") || command.hasPrefix("seek:") {
            let prefix = command.prefix(while: { $0 != ":" }) + ":"
            commands.removeAll { $0.action.hasPrefix(prefix) }
        }
        // Skips are relative: a second click still counts after the first one changed the track.
        let unbound = catalog || command == "next" || command == "previous"
        commands.append(Command(tab: target, video: unbound ? nil : track?.videoID, action: command))
        if command.hasPrefix("volume:"), let level = Double(command.dropFirst(7)) { requestedVolume = (level, Date()) }
        if action == "toggle", var shown = track {
            let now = Date()
            shown.position = shown.elapsed(at: now)
            shown.seen = now
            shown.playing.toggle()
            expectedPlaying = (shown.videoID, shown.playing, shown.position, now)
            track = shown
        }
        if action == "like", let video = track?.videoID, let liked = track?.liked {
            expectedLike = (video, !liked, Date().addingTimeInterval(3))
            track?.liked = !liked
        }
        bridge.wake(tab: target)
    }

    private var latest: String? { connected.max(by: { $0.value < $1.value })?.key }

    func navigate(_ url: URL) -> Bool {
        refresh()
        guard let target = selected ?? latest else { return false }
        navigation = (target, url, Date())
        bridge.wake(tab: target)
        return true
    }

    func openInEdge(_ url: URL) {
        if navigate(url) { return }
        if url.path == "/" {
            guard Date() >= openingMusicUntil else { return }
            openingMusicUntil = Date().addingTimeInterval(8)
        }
        guard let edge = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.edgemac")
        else { navigationError = true; return }
        NSWorkspace.shared.open([url], withApplicationAt: edge, configuration: .init()) { _, error in
            if error != nil { DispatchQueue.main.async { self.navigationError = true } }
        }
    }

    private func refresh() {
        connected = connected.filter { Date().timeIntervalSince($0.value) < Self.tabLifetime }
        if let pending = navigation, Date().timeIntervalSince(pending.sent) >= 5 {
            navigation = nil
            navigationError = true
        }
        tabs = tabs.filter { Date().timeIntervalSince($0.value.seen) < Self.tabLifetime }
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
        var latestTrack = selected.flatMap { tabs[$0] }
        // Keep the clicked heart until Edge confirms it, or give up and show what Edge says.
        if let expected = expectedLike {
            if expected.video != latestTrack?.videoID || latestTrack?.liked == expected.liked || Date() >= expected.until {
                expectedLike = nil
            } else { latestTrack?.liked = expected.liked }
        }
        // The same for Play/Pause, waiting for every queued toggle to be delivered.
        if let expected = expectedPlaying {
            if expected.video != latestTrack?.videoID || Date().timeIntervalSince(expected.at) >= 3
                || (latestTrack?.playing == expected.playing && !commands.contains { $0.action == "toggle" }) {
                expectedPlaying = nil
            } else {
                latestTrack?.playing = expected.playing
                latestTrack?.position = expected.position
                latestTrack?.seen = expected.at
            }
        }
        track = latestTrack
        commands.removeAll {
            Date().timeIntervalSince($0.sent) >= 5 || $0.tab != (selected ?? latest)
                || ($0.video != nil && $0.video != track?.videoID)
        }
        setup.refresh()
    }

    func report(_ state: PlayerReport) -> String {
        lastConnection = Date()
        if let closed = state.closed {
            connected[String(closed)] = nil
            tabs[String(closed)] = nil
        }
        guard let id = state.tab else { refresh(); return "" }
        let tab = String(id)
        connected[tab] = Date()
        tabs[tab] = (state.title ?? "").isEmpty ? nil : Track(state)
        refresh()
        if let reply = state.catalogReply, !reply.isEmpty { results.receive(reply) }
        if let pending = navigation {
            navigation = nil
            return "navigate:" + (selected ?? pending.tab) + ":" + pending.url.absoluteString
        }
        if let index = commands.firstIndex(where: { $0.tab == tab }) {
            return commands.remove(at: index).action
        }
        return ""
    }

    func openSetup() { setup.show() }
    func revokePairing() {
        guard bridge.pairing.revoke() else { problem = "Could not remove the Keychain item."; return }
        connected.removeAll()
        tabs.removeAll()
        commands.removeAll()
        expectedPlaying = nil
        navigation = nil
        lastConnection = nil
        results.dismiss()
        refresh()
        openSetup()
    }
    func checkUpdates() { setup.checkUpdates() }
}
