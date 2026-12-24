import Foundation

func runPlaybackTests() {
    let player = Player()
    @discardableResult
    func report(_ tab: Int, _ start: Int, _ playing: Bool) -> String {
        let fields = "tab=\(tab)&title=Track\(tab)&playing=\(playing)&startedAt=\(start)"
        let result = player.handle("GET /state?\(fields) HTTP/1.1\r\nX-Music-Bridge: __BRIDGE_TOKEN__\r\n\r\n")
        precondition(result.status == "200 OK")
        return result.body
    }

    report(1, 100, true)
    report(2, 0, false)
    precondition(player.track?.title == "Track1", "Opening Home stole playback")
    player.send("toggle")
    report(2, 200, true)
    precondition(report(1, 100, true).isEmpty, "Old tab received a stale toggle")
    precondition(player.track?.title == "Track2", "Late report stole selection")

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
    print("PASS: selection, late state, controls, pause, resume and simultaneous starts")
}
