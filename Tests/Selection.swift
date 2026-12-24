import Foundation

func runPlaybackTests() {
    let player = Player()
    @discardableResult
    func report(_ tab: Int, _ start: Int, _ playing: Bool) -> String {
        let fields = "tab=\(tab)&title=Track\(tab)&videoID=video_\(tab)&playing=\(playing)&startedAt=\(start)"
        let result = player.handle("GET /state?\(fields) HTTP/1.1\r\nX-Music-Bridge: __BRIDGE_TOKEN__\r\n\r\n")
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
    let idle = Player()
    precondition(!idle.navigate(home), "First launch must allow opening Edge")
    let header = "GET /state?tab=4&title= HTTP/1.1\r\nX-Music-Bridge: __BRIDGE_TOKEN__\r\n\r\n"
    precondition(idle.handle(header).status == "200 OK")
    precondition(idle.navigate(search), "Reuse even a tab with no track")
    precondition(idle.handle(header).body == "navigate:4:" + search.absoluteString)
    print("PASS: Home and Search reuse the connected tab with and without a track")
    print("PASS: selection, late state, controls, pause, resume and simultaneous starts")
}
