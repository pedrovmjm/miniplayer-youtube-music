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

        let model = SearchResults { value, expanded in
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
        print("PASS: suggestions, keyboard selection, ordered album rows, collapse and cancellation")
    }
}
