import Foundation

@MainActor
func runPlaybackTests() {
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
    let track = player.track!
    precondition(track.elapsed(at: track.seen.addingTimeInterval(5)) == 15)
    precondition(track.lyricIndex(at: track.seen.addingTimeInterval(10)) == 1)
    player.send("like")
    precondition(player.track?.liked == true, "Heart waited for Edge")
    report(3, 300, true, video: "replacement")
    precondition(player.track?.liked == true, "Stale report cleared the clicked heart")
    precondition(bridge.handle("POST /wait" + host + "X-Music-Bridge: " + token + "\r\nX-Bridge-Version: 1", body: Data(), player: player).status == "wait")
    precondition(bridge.handle("POST /wait" + host, body: Data(), player: player).status == "403 Forbidden")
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
    let idle = Player(bridge: bridge)
    precondition(!idle.navigate(home), "First launch must allow opening Edge")
    let empty = Data(#"{"tab":4,"title":""}"#.utf8)
    precondition(bridge.handle(header, body: empty, player: idle).status == "200 OK")
    precondition(idle.navigate(search), "Reuse even a tab with no track")
    precondition(bridge.handle(header, body: empty, player: idle).body == "navigate:4:" + search.absoluteString)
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
    print("PASS: local signed bundle, wrong release, missing download and modified package")
    print("PASS: pairing, revocation, protocol rejection and version checks")
    print("PASS: seek, volume, progress, lyrics, stale likes and mode changes")
    print("PASS: Home and Search reuse the connected tab with and without a track")
    print("PASS: selection, late state, controls, pause, resume and simultaneous starts")
}
