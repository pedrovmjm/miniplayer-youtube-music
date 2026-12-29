import Foundation

@main
struct CatalogTests {
    typealias Object = [String: Any]

    static func row(_ title: String, video: String? = nil, browse: String? = nil) -> Object {
        let column: Object = ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": title]]]]]
        var fields: Object = ["flexColumns": [column]]
        if let video { fields["playlistItemData"] = ["videoId": video] }
        if let browse { fields["navigationEndpoint"] = ["browseEndpoint": ["browseId": browse]] }
        return ["musicResponsiveListItemRenderer": fields]
    }

    @MainActor
    static func main() async throws {
        let first = row("First", video: "song_1")
        let second = row("Second", video: "song_2")
        let album = row("Collection", browse: "MPREb_test")
        let artist = row("Artist", browse: "UC_test")
        let invalid = row("Invalid", video: "../outside")
        let section = ["itemSectionRenderer": ["contents": [first, first, album, artist, invalid]]]
        let search = try JSONSerialization.data(withJSONObject: ["contents": ["sectionListRenderer": ["contents": [section]]]])
        let results = try MusicResults.parse(search, album: false)
        precondition(results.map(\.kind) == [.song, .album, .artist])
        precondition(results[0].destination?.absoluteString == "https://music.youtube.com/watch?v=song_1")
        precondition(results[2].destination?.path == "/browse/UC_test")

        let shelf = ["musicShelfRenderer": ["contents": [second, first, second]]]
        let related = ["musicCarouselShelfRenderer": ["contents": [first]]]
        let body = ["sectionListRenderer": ["contents": [shelf, related]]]
        let layout = ["twoColumnBrowseResultsRenderer": ["secondaryContents": body]]
        let data = try JSONSerialization.data(withJSONObject: ["contents": layout])
        let tracks = try MusicResults.parse(data, album: true)
        precondition(tracks.map(\.key) == ["song_2", "song_1", "song_2"])

        let card: Object = ["musicTwoRowItemRenderer": [
            "title": ["runs": [["text": "Related"]]],
            "navigationEndpoint": ["browseEndpoint": ["browseId": "UC_other"]]
        ]]
        let artistPage: Object = ["contents": ["sectionListRenderer": ["contents": [
            shelf, ["musicCarouselShelfRenderer": ["contents": [card, album]]]
        ]]]]
        let artistData = try JSONSerialization.data(withJSONObject: artistPage)
        let artistItems = try MusicResults.parse(artistData, album: false, artist: true)
        precondition(artistItems.map(\.key) == ["song_2", "song_1", "UC_other", "MPREb_test"])
        let playlist = row("Collection", browse: "VLPL_test")
        let playlists = try JSONSerialization.data(withJSONObject: ["contents": ["sectionListRenderer": ["contents": [playlist]]]])
        let playlistItems = try MusicResults.parse(playlists, album: false)
        precondition(playlistItems.first?.kind == .playlist)

        func linked(_ title: String, video: String, list: String, button: Bool = false) -> Object {
            var fields = row(title, video: video)["musicResponsiveListItemRenderer"] as! Object
            let endpoint: Object = ["watchEndpoint": ["videoId": video, "playlistId": list]]
            if button {
                fields["overlay"] = ["musicItemThumbnailOverlayRenderer": ["content":
                    ["musicPlayButtonRenderer": ["playNavigationEndpoint": endpoint]]]]
            } else { fields["navigationEndpoint"] = endpoint }
            return ["musicResponsiveListItemRenderer": fields]
        }
        func page(_ rows: [Object], canonical: String? = nil) throws -> Data {
            var root: Object = ["contents": ["sectionListRenderer": ["contents": [["musicShelfRenderer": ["contents": rows]]]]]]
            if let canonical { root["microformat"] = ["microformatDataRenderer": ["urlCanonical": canonical]] }
            return try JSONSerialization.data(withJSONObject: root)
        }
        for button in [false, true] {
            let parsed = try MusicResults.parse(page([second, linked("First", video: "song_1", list: "OLAK_test", button: button)]), album: true)
            precondition(parsed.map(\.list) == ["OLAK_test", "OLAK_test"], "A track lost its album")
        }
        let canonical = try MusicResults.parse(page([first], canonical: "https://music.youtube.com/playlist?list=OLAK_page"), album: true)
        precondition(canonical[0].list == "OLAK_page")
        precondition(canonical[0].playback?.absoluteString == "https://music.youtube.com/watch?v=song_1&list=OLAK_page")
        precondition(canonical[0].destination?.absoluteString == "https://music.youtube.com/watch?v=song_1", "Shared link changed")
        let unsafeList = try MusicResults.parse(page([linked("First", video: "song_1", list: "a&v=other")]), album: true)
        precondition(unsafeList[0].list == nil && unsafeList[0].playback == unsafeList[0].destination)
        // Search results carry radio lists, which must not change what a searched song does.
        let searched = try MusicResults.parse(page([linked("First", video: "song_1", list: "RDAMVMsong_1")]), album: false)
        precondition(searched[0].list == nil)

        let listed = try MusicResults.parse(page([linked("Second", video: "song_2", list: "OLAK_test"),
                                                  linked("First", video: "song_1", list: "OLAK_test")]), album: true)
        let albums = SearchResults(lookup: { _, expanded in expanded ? listed : [results[1], results[0]] })
        var opened: [String] = []
        var sent: [String] = []
        albums.open = { opened.append($0.absoluteString) }
        albums.send = { sent.append($0) }
        let watch = "https://music.youtube.com/watch?v="
        albums.update("latest")
        await albums.pending?.value
        precondition(albums.playAll == nil)
        albums.choose(albums.rows[1].item)
        precondition(sent == ["play:song_1"] && opened.isEmpty, "A searched song changed behavior")
        albums.toggleAlbum(results[1])
        await albums.pending?.value
        albums.play()
        albums.choose(albums.rows[2].item, at: 2)
        precondition(opened == [watch + "song_2&list=OLAK_test", watch + "song_1&list=OLAK_test"])
        albums.toggleAlbum(results[1])
        precondition(albums.playAll == nil)
        opened = []
        albums.openAlbum(id: "MPREb_test", title: "Collection")
        await albums.pending?.value
        albums.play()
        precondition(opened == [watch + "song_2&list=OLAK_test"] && sent.count == 1)

        let model = SearchResults(artist: { key in
            guard key == "UC_test" else { throw URLError(.badURL) }
            return artistItems
        }) { value, expanded in
            precondition(value == (expanded ? "MPREb_test" : "latest"))
            return expanded ? tracks : results
        }
        model.update("old")
        model.update("latest")
        await model.pending?.value
        precondition(model.rows.count == 3 && model.selection == nil)
        model.move(1)
        precondition(model.selection == 0)
        model.move(-1)
        precondition(model.selection == nil)
        model.toggleAlbum(results[1])
        await model.pending?.value
        precondition(model.rows.map(\.number) == [nil, nil, 1, 2, 3, nil])
        model.move(1)
        precondition(model.rows[model.selection!].item.key == "song_2")
        model.toggleAlbum(results[1])
        precondition(model.suggestions == results && model.tracks.isEmpty)
        model.toggleAlbum(results[1])
        model.dismiss()
        await Task.yield()
        precondition(model.rows.isEmpty && model.height == 0 && model.selection == nil)
        // Collapse is presentation-only. The in-flight model stays alive beneath the bubble.
        model.update("latest")
        model.library()
        model.back()
        await model.pending?.value
        precondition(model.suggestions == results)
        model.move(1)
        model.scrollID = results[2].id
        model.choose(results[2])
        await model.pending?.value
        precondition(model.suggestions == artistItems && model.canGoBack)
        model.choose(results[1])
        await model.pending?.value
        model.move(1)
        model.scrollID = "track-1"
        var command = ""
        model.send = { command = $0 }
        model.choose(model.rows[model.selection!].item, at: model.selection)
        precondition(command == "play:song_2")
        model.library()
        let interrupted = command
        model.back()
        precondition(model.tracks == tracks && model.scrollID == "track-1" && model.selection == 4)
        model.back()
        precondition(model.selection == 2 && model.scrollID == results[2].id && model.suggestions == results)
        model.openArtist(id: nil, title: "Unknown")
        precondition(!model.status.isEmpty && model.suggestions == results)
        model.openArtist(id: "UC_broken", title: "Unknown")
        await model.pending?.value
        precondition(model.canRetry)
        model.back()

        func answer(_ message: String, _ body: Object) throws {
            let request = try JSONSerialization.jsonObject(with: Data(message.dropFirst(8).utf8)) as! Object
            var reply = body
            reply["id"] = request["id"]
            model.receive(String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self))
        }
        let collection = ["key": "VLPL_test", "title": "Collection", "subtitle": ""]
        model.library()
        try answer(interrupted, ["error": "stale"])
        precondition(model.status == "Loading…")
        try answer(command, ["items": [collection]])
        precondition(model.playAll == nil, "A library is not one list")
        model.choose(model.suggestions[0])
        precondition(model.playAll == nil, "Play appeared before the tracks did")
        let song = ["key": "song_1", "title": "First", "subtitle": ""]
        try answer(command, ["items": Array(repeating: song, count: 48), "more": "page"])
        precondition(model.rows.count == 48 && model.canLoadMore)
        model.loadMore()
        try answer(command, ["items": [song]])
        precondition(model.rows.count == 49 && Set(model.rows.map(\.id)).count == 49)
        precondition(model.rows.allSatisfy { $0.item.list == "PL_test" }, "A later page lost its playlist")
        precondition(model.playAll?.absoluteString == "https://music.youtube.com/watch?v=song_1&list=PL_test")
        var chosen: URL?
        model.open = { chosen = $0 }
        model.choose(model.rows[1].item, at: 1)
        precondition(chosen == model.playAll)
        model.destinations(model.rows[0].item)
        try answer(command, ["items": [collection]])
        precondition(model.playAll == nil, "Choosing a save destination must not offer Play")
        model.choose(model.suggestions[0])
        try answer(command, ["saved": true])
        precondition(model.status.contains("First") && model.status.contains("Collection"))
        model.back()
        model.back()
        model.toggleAlbum(results[1])
        model.update("latest")
        await model.pending?.value
        precondition(model.albumID == nil && model.tracks.isEmpty && !model.canGoBack)
        print("PASS: artist cards, Back, scroll restoration, stale replies, paging and playlist confirmations")
        print("PASS: suggestions, keyboard selection, ordered album rows, collapse and cancellation")
    }
}
