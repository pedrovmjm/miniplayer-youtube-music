import AppKit
import SwiftUI

@MainActor
func runPlaybackTests() async {
    runInputTests()
    let pairing = Pairing(persistent: false)
    let bridge = Bridge(pairing: pairing)
    let player = Player(bridge: bridge)
    let host = " HTTP/1.1\r\nHost: 127.0.0.1:43827\r\n"
    let request = "POST /connect" + host + "Origin: " + Pairing.extensionOrigins.first!
    var prompts = 0
    bridge.onConnectionRequest = { prompts += 1 }
    precondition(bridge.handle("POST /connect" + host + "Origin: chrome-extension://other", body: Data(), player: player).status == "403 Forbidden")
    precondition(bridge.handle("POST /connect" + host, body: Data(), player: player).status == "403 Forbidden")
    precondition(!pairing.isPending(), "A foreign origin raised a prompt")
    precondition(bridge.handle(request, body: Data(), player: player).status == "202 Accepted")
    precondition(bridge.handle(request, body: Data(), player: player).status == "202 Accepted")
    precondition(prompts == 1 && pairing.token == nil, "Connected without approval")
    pairing.decline()
    precondition(bridge.handle(request, body: Data(), player: player).status == "403 Forbidden")
    pairing.allowRequests()
    pairing.approve()
    precondition(bridge.handle(request, body: Data(), player: player).status == "202 Accepted", "Approved with nothing pending")
    pairing.approve()
    precondition(pairing.connect(now: Date().addingTimeInterval(91)) == nil, "Approval did not expire")
    pairing.approve(now: Date().addingTimeInterval(91))
    let token = pairing.connect()!
    precondition(token.count == 64)
    precondition(bridge.handle(request, body: Data(), player: player).status == "202 Accepted", "One approval, one secret")
    let base = "POST /state" + host + "X-Music-Bridge: " + token
    let header = base + "\r\nX-Bridge-Version: 1"
    precondition(bridge.handle(base, body: Data(), player: player).status == "409 Conflict")
    precondition(bridge.handle(header, body: Data(), player: player).status == "400 Bad Request")
    precondition(bridge.handle(header + "\r\nOrigin: https://example.org", body: Data(), player: player).status == "403 Forbidden")

    @discardableResult
    func report(_ tab: Int, _ start: Int, _ playing: Bool, video: String? = nil) -> String {
        let state: [String: Any] = ["tab": tab, "title": "Track\(tab)", "videoID": video ?? "video_\(tab)",
                                    "playing": playing, "startedAt": start, "position": 10, "duration": 200,
                                    "canSeek": true, "canVolume": true, "volume": 0.5, "liked": false,
                                    "lyrics": [["time": 0, "text": "A"], ["time": 20, "text": "B"]]]
        let result = bridge.handle(header, body: try! JSONSerialization.data(withJSONObject: state), player: player)
        precondition(result.status == "200 OK")
        return result.body
    }

    report(1, 100, true)
    report(2, 0, false)
    precondition(player.track?.title == "Track1", "Opening Home stole playback")
    let home = URL(string: "https://music.youtube.com/")!
    let search = URL(string: "https://music.youtube.com/search?q=rock%20%26%20pop")!
    precondition(player.navigate(home))
    precondition(report(2, 0, false) == "navigate:1:" + home.absoluteString)
    precondition(report(1, 100, true).isEmpty, "Home delivered twice")
    precondition(player.navigate(search))
    precondition(report(1, 100, true) == "navigate:1:" + search.absoluteString)
    precondition(player.track?.playing == true)
    player.send("toggle")
    report(2, 200, true)
    precondition(report(1, 100, true).isEmpty, "Old tab received a stale toggle")
    precondition(player.track?.title == "Track2", "Late report stole selection")

    precondition(player.navigate(home))
    precondition(report(1, 0, false) == "navigate:2:" + home.absoluteString)
    precondition(player.track?.videoID == "video_2")
    player.send("next")
    precondition(report(1, 0, false).isEmpty)
    precondition(report(2, 200, true) == "next")
    precondition(report(2, 200, true).isEmpty, "Command delivered twice")
    // The global playback shortcuts send these commands without touching the panel.
    for action in [Shortcut.playPause, .next, .previous] {
        player.send(action.playbackCommand!)
        precondition(report(2, 200, true) == action.playbackCommand!, "Playback shortcut not delivered")
    }
    report(2, 0, false)
    precondition(player.track?.title == "Track2" && player.track?.playing == false)
    report(1, 300, true)
    precondition(player.track?.title == "Track1")
    report(3, 300, true)
    precondition(player.track?.title == "Track3", "Tie must match the worker's tab order")
    player.send("like")
    precondition(report(3, 300, true, video: "replacement").isEmpty, "Like followed a track change")
    player.send("seek:42")
    player.send("seek:51")
    player.adjustVolume(0.05)
    player.adjustVolume(0.05)
    precondition(report(1, 300, true).isEmpty)
    precondition(report(3, 300, true, video: "replacement") == "seek:51")
    precondition(report(3, 300, true, video: "replacement").hasPrefix("volume:0.6"))
    // That report still carried the old level; the next scroll must not fall back to it.
    player.adjustVolume(0.01)
    precondition(report(3, 300, true, video: "replacement").hasPrefix("volume:0.61"), "Scroll restarted from a stale level")
    let track = player.track!
    precondition(track.elapsed(at: track.seen.addingTimeInterval(5)) == 15)
    precondition(track.lyricIndex(at: track.seen.addingTimeInterval(10)) == 1)
    player.send("like")
    precondition(player.track?.liked == true, "Heart waited for Edge")
    report(3, 300, true, video: "replacement")
    precondition(player.track?.liked == true, "Stale report cleared the clicked heart")
    let wait = "POST /wait" + host + "X-Music-Bridge: " + token + "\r\nX-Bridge-Version: 1"
    let short = wait + "\r\nX-Bridge-Wait: short"
    // The commands above found no parked request, so the next one collects the last wake.
    precondition(bridge.handle(short, body: Data(), player: player).body == "3", "A wake without a listener was lost")
    precondition(bridge.handle(short, body: Data(), player: player) == ("wait", "3"), "Wake delivered twice")
    precondition(bridge.handle(wait, body: Data(), player: player) == ("wait", "20"), "Older extensions need the long wait")
    precondition(bridge.handle("POST /wait" + host, body: Data(), player: player).status == "403 Forbidden")
    // Two quick clicks skip two tracks, even though the first one changes the track.
    player.send("next")
    player.send("next")
    precondition(report(3, 300, true, video: "replacement") == "next")
    precondition(report(3, 300, true, video: "skipped") == "next", "Second skip was dropped")
    precondition(report(3, 300, true, video: "replacement").isEmpty)
    player.send("toggle")
    precondition(player.track?.playing == false, "Play/Pause waited for Edge")
    precondition(report(3, 300, true, video: "replacement") == "toggle")
    precondition(player.track?.playing == false, "Stale report undid the click")
    report(3, 300, false, video: "replacement")
    report(3, 300, true, video: "replacement")
    precondition(player.track?.playing == true, "Kept overriding after Edge confirmed")
    player.send("toggle")
    player.send("toggle")
    player.send("toggle")
    for _ in 1...3 { precondition(report(3, 300, true, video: "replacement") == "toggle") }
    precondition(player.track?.playing == false)
    try? await Task.sleep(for: .seconds(3.1))
    report(3, 300, true, video: "replacement")
    precondition(player.track?.playing == true, "Unconfirmed Play/Pause did not revert")
    for diameter in stride(from: CGFloat(54), through: 112, by: 2) {
        let button = bubbleControlSize(diameter)
        precondition(button.width * 3 <= diameter && button.height <= diameter, "Hover controls are cut off")
    }
    report(3, 0, false)
    report(1, 0, false)
    let paused = player.track!
    precondition(paused.elapsed(at: paused.seen.addingTimeInterval(60)) == 10)
    let live = try! JSONDecoder().decode(PlayerReport.self, from: Data(#"{"duration":0,"canSeek":true}"#.utf8))
    precondition(!Track(live).canSeek)
    player.query = "test"
    player.setMode(.bubble)
    player.setMode(.expanded)
    precondition(player.query == "test" && player.panelSize == expandedPanelSize)
    for mode in [PlayerMode.mini, .expanded] {
        player.setMode(mode)
        let size = player.panelSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PlayerView(player: player, results: player.results))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(200))
        // Points are measured from the top left of the panel.
        func drags(_ x: CGFloat, _ y: CGFloat) -> Bool {
            host.hitTest(NSPoint(x: x, y: size.height - y)) is DragSurface.DragView
        }
        let art: CGFloat = mode == .mini ? 56 : 96
        precondition(drags(18 + art / 2, 13 + art / 2), "Artwork does not drag")
        precondition(stride(from: 13, to: 13 + art, by: 1).contains { drags(18 + art + 14, $0) }, "Title does not drag")
        precondition(drags(8, size.height / 2) && drags(size.width / 2, size.height - 5), "Empty space does not drag")
        precondition(!drags(size.width - 31, 13 + art / 2), "Collapse button became a drag handle")
        window.close()
    }
    player.setMode(.expanded)
    // A listed track travels as a navigation, which carries its list to any extension version.
    let listed = Player(bridge: bridge)
    try! listed.start()
    let empty5 = Data(#"{"tab":5,"title":""}"#.utf8)
    precondition(bridge.handle(header, body: empty5, player: listed).status == "200 OK")
    let track5 = MusicItem(kind: .song, key: "song_1", title: "First", subtitle: "", list: "PL_test")
    listed.results.choose(track5)
    precondition(bridge.handle(header, body: empty5, player: listed).body
                 == "navigate:5:https://music.youtube.com/watch?v=song_1&list=PL_test")
    let idle = Player(bridge: bridge)
    precondition(!idle.navigate(home), "First launch must allow opening Edge")
    let empty = Data(#"{"tab":4,"title":""}"#.utf8)
    precondition(bridge.handle(header, body: empty, player: idle).status == "200 OK")
    precondition(idle.navigate(search), "Reuse even a tab with no track")
    precondition(bridge.handle(header, body: empty, player: idle).body == "navigate:4:" + search.absoluteString)
    // A hidden tab may be late: it must stay usable past the old six second limit.
    let slow = Player(bridge: bridge)
    let paused4: [String: Any] = ["tab": 4, "title": "Paused", "videoID": "video_4", "playing": false]
    let late = try! JSONSerialization.data(withJSONObject: paused4)
    precondition(bridge.handle(header, body: late, player: slow).status == "200 OK")
    try! await Task.sleep(for: .seconds(7))
    precondition(slow.navigate(home), "Dropped a slowed tab")
    precondition(slow.track?.title == "Paused")
    slow.send("toggle")
    precondition(bridge.handle(short, body: Data(), player: slow) == ("200 OK", "4"))
    precondition(bridge.handle(header, body: late, player: slow).body == "navigate:4:" + home.absoluteString)
    precondition(bridge.handle(header, body: late, player: slow).body == "toggle")
    // A closed tab disappears without waiting for that limit.
    let closed = Data(#"{"type":"closed","tab":null,"closed":4}"#.utf8)
    precondition(bridge.handle(header, body: closed, player: slow).status == "200 OK")
    precondition(slow.track == nil && !slow.hasTab && !slow.navigate(home), "Kept a closed tab")
    precondition(pairing.revoke())
    precondition(bridge.handle(header, body: empty, player: idle).status == "403 Forbidden")
    precondition(pairing.connect() == nil && pairing.blocked, "Revocation must not prompt again")
    pairing.allowRequests()
    precondition(pairing.connect() == nil)
    pairing.approve()
    precondition(pairing.connect() != token)
    let release = Release(tag_name: "v0.10.0", assets: [])
    precondition(release.isNewer(than: "0.9.9") && !release.isNewer(than: "1.0.0"))
    let bundle = Bundle.main
    let installed = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
    let original = bundle.bundleURL
    let scratch = original.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let copy = scratch.appendingPathComponent(original.lastPathComponent)
    try! FileManager.default.copyItem(at: original, to: copy)
    precondition(Release.valid(copy, version: installed), "Rejected a matching local signed bundle")
    precondition(!Release.valid(copy, version: "999.1.1"))
    precondition(!Release.valid(scratch.appendingPathComponent("missing.app"), version: installed))
    let info = copy.appendingPathComponent("Contents/Info.plist")
    try! Data("<invalid/>".utf8).write(to: info)
    precondition(!Release.valid(copy, version: installed), "Accepted a modified candidate")
    precondition(!Release(tag_name: "v1.2.3-draft", assets: []).isNewer(than: "0.9.0"))
    precondition(pairing.token != nil, "Update verification cleared pairing")
    await runUpdateTests(scratch: scratch, pairing: pairing)
    print("PASS: local signed bundle, wrong release, missing download and modified package")
    print("PASS: pairing, revocation, protocol rejection and version checks")
    print("PASS: consecutive skips, immediate Play/Pause and hover controls that fit the bubble")
    print("PASS: mini and expanded drag by artwork, title and empty space")
    print("PASS: seek, volume, progress, lyrics, stale likes and mode changes")
    print("PASS: Home and Search reuse the connected tab with and without a track")
    print("PASS: slowed tabs stay connected, closed tabs leave and missed wakes are kept")
    print("PASS: selection, late state, controls, pause, resume and simultaneous starts")
}

@MainActor
private func runInputTests() {
    _ = NSApplication.shared
    let panel = FloatingPlayerPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    var moves = 0
    panel.moveBubble = { _, _ in moves += 1 }
    func optionLeft() {
        let arrow = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .numericPad, .function],
                                         timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: arrow,
                                         charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 123)!)
    }
    let editor = NSTextView(frame: panel.contentView!.bounds)
    panel.contentView!.addSubview(editor)
    editor.string = "one two"
    precondition(panel.makeFirstResponder(editor))
    editor.setSelectedRange(NSRange(location: 7, length: 0))
    optionLeft()
    precondition(moves == 0 && editor.selectedRange().location == 4, "Option-Left did not move by word")
    precondition(panel.makeFirstResponder(nil))
    optionLeft()
    precondition(moves == 1, "Option-Left did not move the player")
    print("PASS: Option-Arrows edit focused text and otherwise move the player")

    let view = DragSurface.DragView()
    var steps: [Double] = []
    view.surface.onScroll = { steps.append($0) }
    func scroll(_ units: CGScrollEventUnit, _ amount: Int32) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 1,
                            wheel1: amount, wheel2: 0, wheel3: 0)!
        view.scrollWheel(with: NSEvent(cgEvent: event)!)
    }
    scroll(.pixel, 2)
    scroll(.pixel, -30)
    scroll(.line, 1)
    scroll(.line, -3)
    precondition(steps.count == 4 && abs(steps[0] - 0.004) < 1e-9 && abs(steps[1] + 0.06) < 1e-9,
                 "Trackpad volume is not proportional: \(steps)")
    precondition(steps[2] == 0.05 && steps[3] == -0.05, "A wheel notch is not one step: \(steps)")
    print("PASS: trackpad scrolling is proportional and a wheel notch is one step")
}

/// Serves the release asset from memory, so downloads never leave the machine.
private final class AssetServer: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func run(_ tool: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardError = FileHandle.nullDevice
    try! process.run()
    process.waitUntilExit()
    precondition(process.terminationStatus == 0, tool + " failed")
}

/// test.sh signs with an identifier requirement, so a rebuilt bundle counts as the same signer.
@MainActor
private func runUpdateTests(scratch: URL, pairing: Pairing) async {
    let files = FileManager.default
    let downloads = scratch.appendingPathComponent("downloads")
    try! files.createDirectory(at: downloads, withIntermediateDirectories: false)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [AssetServer.self]
    let session = URLSession(configuration: configuration)
    #if arch(arm64)
    let name = "Miniplayer-arm64.zip"
    #else
    let name = "Miniplayer-x86_64.zip"
    #endif
    let link = URL(string: "https://github.com/pedrovmjm/miniplayer-youtube-music/releases/download/v999.0.0/" + name)!
    let release = Release(tag_name: "v999.0.0", assets: [.init(name: name, browser_download_url: link)])

    func archive(protocolVersion: String) -> Data {
        let folder = scratch.appendingPathComponent(UUID().uuidString)
        try! files.createDirectory(at: folder, withIntermediateDirectories: false)
        let app = folder.appendingPathComponent("Miniplayer.app")
        try! files.copyItem(at: Bundle.main.bundleURL, to: app)
        let info = app.appendingPathComponent("Contents/Info.plist").path
        run("/usr/libexec/PlistBuddy", ["-c", "Set :CFBundleShortVersionString 999.0.0",
                                        "-c", "Set :BridgeProtocol " + protocolVersion, info])
        run("/usr/bin/codesign", ["--force", "--sign", "-",
                                  "-r=designated => identifier \"local.musicdesktop.miniplayer\"", app.path])
        let zip = folder.appendingPathComponent(name)
        run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        return try! Data(contentsOf: zip)
    }

    func rejected(_ status: Int, _ body: Data, _ expected: Release.Failure) async {
        AssetServer.status = status
        AssetServer.body = body
        do {
            _ = try await release.download(session: session, to: downloads)
            preconditionFailure("Accepted a bad download")
        } catch { precondition(error as? Release.Failure == expected, "Unexpected failure: \(error)") }
        precondition(try! files.contentsOfDirectory(atPath: downloads.path).isEmpty, "Left a rejected download behind")
    }

    let upgrade = archive(protocolVersion: "1")
    await rejected(404, upgrade, .unavailable)
    await rejected(200, Data("truncated".utf8), .invalidSignature)
    await rejected(200, archive(protocolVersion: "2"), .invalidSignature)

    let token = pairing.token
    let defaults = UserDefaults.standard
    defaults.set("kept", forKey: "updateTest")
    defer { defaults.removeObject(forKey: "updateTest") }
    AssetServer.status = 200
    AssetServer.body = upgrade
    let app = try! await release.download(session: session, to: downloads)
    precondition(files.fileExists(atPath: app.path))
    precondition(pairing.token == token && defaults.string(forKey: "updateTest") == "kept")
    print("PASS: failed and truncated downloads, incompatible bridge and verified upgrade")
}
