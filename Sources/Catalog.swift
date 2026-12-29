import Combine
import Foundation

struct MusicItem: Identifiable, Equatable {
    enum Kind: String { case song = "Song", artist = "Artist", album = "Album", playlist = "Playlist" }
    let kind: Kind
    let key: String
    let title: String
    let subtitle: String
    var artistID: String? = nil
    var alreadySaved = false
    /// The album or playlist a track was listed in, so that playing it queues the rest.
    var list: String? = nil
    var id: String { kind.rawValue + ":" + key }

    var destination: URL? {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "music.youtube.com"
        if kind == .song {
            url.path = "/watch"
            url.queryItems = [URLQueryItem(name: "v", value: key)]
        } else {
            url.path = "/browse/" + key
        }
        return url.url
    }

    /// Where to play this item. Unlike the shareable link, it keeps the surrounding list.
    var playback: URL? {
        guard kind == .song, let list, let destination else { return destination }
        var url = URLComponents(url: destination, resolvingAgainstBaseURL: false)
        url?.queryItems?.append(URLQueryItem(name: "list", value: list))
        return url?.url
    }
}

// Read metadata only. Keep changes to the website's response format local to this parser.
enum MusicResults {
    typealias Object = [String: Any]

    private static func runs(_ column: Object) -> [Object] {
        let renderer = column["musicResponsiveListItemFlexColumnRenderer"] as? Object
        let text = renderer?["text"] as? Object
        return text?["runs"] as? [Object] ?? []
    }

    private static func listID(_ value: String?) -> String? {
        value?.range(of: #"^[a-zA-Z0-9_-]{1,128}$"#, options: .regularExpression) == nil ? nil : value
    }

    // An album's tracks name its playlist in their title link or their play button.
    private static func trackList(_ row: Object) -> String? {
        let title = (row["flexColumns"] as? [Object])?.first.flatMap { runs($0).first }
        let overlay = (row["overlay"] as? Object)?["musicItemThumbnailOverlayRenderer"] as? Object
        let button = (overlay?["content"] as? Object)?["musicPlayButtonRenderer"] as? Object
        return [row["navigationEndpoint"], title?["navigationEndpoint"], button?["playNavigationEndpoint"]]
            .lazy.compactMap { (($0 as? Object)?["watchEndpoint"] as? Object)?["playlistId"] as? String }
            .compactMap(listID).first
    }

    private static func pageList(_ root: Object) -> String? {
        let microformat = (root["microformat"] as? Object)?["microformatDataRenderer"] as? Object
        let address = (microformat?["urlCanonical"] as? String).flatMap(URLComponents.init(string:))
        return listID(address?.queryItems?.first { $0.name == "list" }?.value)
    }

    private static func item(_ row: Object) -> MusicItem? {
        guard let columns = row["flexColumns"] as? [Object], let first = columns.first,
              let title = runs(first).first?["text"] as? String, !title.isEmpty else { return nil }
        let byline = columns.dropFirst().first.map(runs) ?? []
        let artistRun = byline.first { run in
            let link = run["navigationEndpoint"] as? Object
            let browse = link?["browseEndpoint"] as? Object
            return (browse?["browseId"] as? String)?.hasPrefix("UC") == true
        }
        let artist = artistRun?["text"] as? String
        let artistLink = artistRun?["navigationEndpoint"] as? Object
        let artistID = (artistLink?["browseEndpoint"] as? Object)?["browseId"] as? String
        let subtitle = artist ?? byline.compactMap { $0["text"] as? String }.joined()
        let endpoint = row["navigationEndpoint"] as? Object ?? runs(first).first?["navigationEndpoint"] as? Object
        let browse = endpoint?["browseEndpoint"] as? Object
        let watch = endpoint?["watchEndpoint"] as? Object
        let data = row["playlistItemData"] as? Object
        let kind: MusicItem.Kind
        let key: String
        if let id = browse?["browseId"] as? String, id.hasPrefix("VL") {
            kind = .playlist
            key = id
        } else if let id = browse?["browseId"] as? String, id.hasPrefix("MPRE") {
            kind = .album
            key = id
        } else if let id = browse?["browseId"] as? String, id.hasPrefix("UC") {
            kind = .artist
            key = id
        } else if let id = data?["videoId"] as? String ?? watch?["videoId"] as? String {
            kind = .song
            key = id
        } else { return nil }
        guard key.range(of: #"^[a-zA-Z0-9_-]{1,128}$"#, options: .regularExpression) != nil else { return nil }
        return MusicItem(kind: kind, key: key, title: title, subtitle: subtitle, artistID: artistID)
    }

    private static func card(_ renderer: Object) -> MusicItem? {
        guard let title = renderer["title"] as? Object, let runs = title["runs"] as? [Object] else { return nil }
        let column = ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": runs]]]
        return item(["flexColumns": [column], "navigationEndpoint": renderer["navigationEndpoint"] ?? [:]])
    }

    static func parse(_ data: Data, album: Bool, artist: Bool = false) throws -> [MusicItem] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
              let contents = root["contents"] as? Object else { throw URLError(.cannotParseResponse) }
        var results: [MusicItem] = []
        var seen = Set<String>()
        func visit(_ value: Any) {
            if let array = value as? [Any] {
                for element in array { visit(element) }
                return
            }
            guard let node = value as? Object else { return }
            if let row = node["musicResponsiveListItemRenderer"] as? Object {
                if var entry = item(row), album ? entry.kind == .song : seen.insert(entry.id).inserted {
                    // Search and artist songs keep playing on their own.
                    if album { entry.list = trackList(row) }
                    results.append(entry)
                }
                return
            }
            if artist, let renderer = node["musicTwoRowItemRenderer"] as? Object,
               let entry = card(renderer), seen.insert(entry.id).inserted {
                results.append(entry)
                return
            }
            // Ignore the related albums carousel and menus on album pages.
            if album && node["musicCarouselShelfRenderer"] != nil { return }
            for key in ["twoColumnBrowseResultsRenderer", "secondaryContents", "tabbedSearchResultsRenderer",
                        "singleColumnBrowseResultsRenderer", "tabs", "tabRenderer", "content",
                        "sectionListRenderer", "itemSectionRenderer", "contents", "musicShelfRenderer", "musicPlaylistShelfRenderer",
                        "musicCardShelfRenderer", "musicCarouselShelfRenderer"] {
                if let child = node[key] { visit(child) }
            }
        }
        visit(contents)
        if album {
            // Every track belongs to the same list, even one the site did not link.
            let list = pageList(root) ?? results.lazy.compactMap(\.list).first
            for index in results.indices where results[index].list == nil { results[index].list = list }
        }
        if album || artist { return results }
        // Keep the top result, then give other result types space above the fold.
        var kinds = Set<String>()
        let first = results.filter { kinds.insert($0.kind.rawValue).inserted }
        return Array((first + results.filter { !first.contains($0) }).prefix(7))
    }
}

actor MusicCatalog {
    private let origin = URL(string: "https://music.youtube.com")!
    private let session = URLSession(configuration: .ephemeral)
    private var version: String?
    private let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36"

    private func load(_ url: URL, body: [String: Any]? = nil) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (bytes, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return bytes
    }

    func lookup(_ value: String, album: Bool = false, artist: Bool = false) async throws -> [MusicItem] {
        if version == nil {
            let page = String(decoding: try await load(origin), as: UTF8.self)
            guard let match = page.firstMatch(of: #/"INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)"/#) else {
                throw URLError(.cannotParseResponse)
            }
            version = String(match.1)
        }
        try Task.checkCancellation()
        guard let version else { throw URLError(.cannotParseResponse) }
        let client = ["clientName": "WEB_REMIX", "clientVersion": version]
        let path = album || artist ? "browse" : "search"
        let params: [String: Any] = ["context": ["client": client], album || artist ? "browseId" : "query": value]
        let data = try await load(origin.appendingPathComponent("youtubei/v1/" + path), body: params)
        return try MusicResults.parse(data, album: album, artist: artist)
    }
}

@MainActor
final class SearchResults: ObservableObject {
    typealias Lookup = @Sendable (String, Bool) async throws -> [MusicItem]
    private let lookup: Lookup
    private let artistLookup: @Sendable (String) async throws -> [MusicItem]

    nonisolated init(artist: (@Sendable (String) async throws -> [MusicItem])? = nil, lookup: Lookup? = nil) {
        let catalog = MusicCatalog()
        self.lookup = lookup ?? { value, album in try await catalog.lookup(value, album: album) }
        self.artistLookup = artist ?? { try await catalog.lookup($0, artist: true) }
    }

    struct Row: Identifiable {
        let item: MusicItem
        let number: Int?
        var id: String { number.map { "track-\($0)" } ?? item.id }
    }

    private enum Page: Equatable {
        case search(String), album(MusicItem), artist(MusicItem), library, playlist(MusicItem), destinations(MusicItem)

        var title: String {
            switch self {
            case .search: return ""
            case .library: return "Library"
            case .album(let item), .artist(let item), .playlist(let item): return item.title
            case .destinations(let item): return "Save “\(item.title)” to…"
            }
        }
    }

    private struct Snapshot {
        var page: Page
        var items: [MusicItem] = []
        var albumID: String?
        var tracks: [MusicItem] = []
        var selection: Int?
        var scrollID: String?
        var loading = false
        var status = ""
        var retry = false
        var more: String?
    }

    @Published private var current = Snapshot(page: .search(""))
    @Published private var history: [Snapshot] = []
    private(set) var pending: Task<Void, Never>?
    var send: ((String) -> Void)?
    var open: ((URL) -> Void)?
    private var waiting: String?
    private var savingTo: MusicItem?

    var suggestions: [MusicItem] { current.items }
    var tracks: [MusicItem] { current.tracks }
    var albumID: String? { current.albumID }
    var selection: Int? { current.selection }
    var status: String { current.status }
    var title: String { current.page.title }
    var canGoBack: Bool { !history.isEmpty }
    var canRetry: Bool { current.retry }
    var canLoadMore: Bool { current.more != nil && waiting == nil && !canRetry }
    var canAddSelection: Bool {
        guard let selection, rows.indices.contains(selection) else { return false }
        return rows[selection].item.kind == .song
    }

    func selectedDestinations() {
        guard canAddSelection, let selection else { return }
        destinations(rows[selection].item)
    }
    var scrollID: String? {
        get { current.scrollID }
        set { if let newValue, newValue != current.scrollID { current.scrollID = newValue } }
    }

    var rows: [Row] {
        switch current.page {
        case .album, .playlist:
            return numbered(suggestions)
        default:
            return suggestions.flatMap { item in
                [Row(item: item, number: nil)] + (item.id == albumID ? numbered(tracks) : [])
            }
        }
    }

    // Plays the open album or playlist, or the expanded album, from its first track.
    var playAll: URL? {
        let listed: [MusicItem]
        switch current.page {
        case .album, .playlist: listed = suggestions
        default: listed = tracks
        }
        return listed.first.flatMap { $0.list == nil ? nil : $0.playback }
    }

    func play() {
        if let playAll { open?(playAll) }
    }

    private func numbered(_ items: [MusicItem]) -> [Row] {
        items.enumerated().map { Row(item: $0.element, number: $0.offset + 1) }
    }

    var height: CGFloat {
        CGFloat(min(suggestions.count + tracks.count, 6) * 39
                + (status.isEmpty ? 0 : 32) + (canGoBack ? 30 : 0) + (canLoadMore ? 28 : 0))
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
        waiting = nil
        savingTo = nil
    }

    func dismiss() {
        cancel()
        history = []
        current = Snapshot(page: .search(""))
    }

    func update(_ text: String) {
        dismiss()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2 else { return }
        current.page = .search(value)
        load()
    }

    private func push(_ page: Page) {
        guard current.page != page, savingTo == nil else { return }
        cancel()
        history.append(current)
        current = Snapshot(page: page)
        load()
    }

    func back() {
        guard let previous = history.popLast() else { return }
        cancel()
        current = previous
        // Resume a request interrupted by navigation, preserving completed pages.
        if current.loading {
            if let albumID, let album = suggestions.first(where: { $0.id == albumID }) {
                current.albumID = nil
                toggleAlbum(album)
            } else {
                load()
            }
        }
    }

    func feedback(_ text: String) {
        current.status = text
        current.retry = false
    }

    func library() { push(.library) }
    func destinations(_ song: MusicItem) { push(.destinations(song)) }

    func openArtist(id: String?, title: String) {
        guard let id, id.hasPrefix("UC") else {
            feedback("Artist unavailable. Search by name.")
            return
        }
        push(.artist(MusicItem(kind: .artist, key: id, title: title, subtitle: "")))
    }

    func openAlbum(id: String?, title: String) {
        guard let id, id.hasPrefix("MPRE") else {
            feedback("Album unavailable.")
            return
        }
        push(.album(MusicItem(kind: .album, key: id, title: title, subtitle: "")))
    }

    func choose(_ item: MusicItem, at index: Int? = nil) {
        current.selection = index ?? rows.firstIndex(where: { $0.item == item })
        switch item.kind {
        case .artist: openArtist(id: item.key, title: item.title)
        case .album: toggleAlbum(item)
        case .song:
            // Navigation carries the list, and every extension version already follows it.
            if item.list != nil, let url = item.playback { open?(url) }
            else { send?("play:" + item.key) }
        case .playlist:
            if case .destinations(let song) = current.page {
                guard savingTo == nil, waiting == nil else { return }
                guard !item.alreadySaved else {
                    feedback("Track already in playlist.")
                    return
                }
                savingTo = item
                request("add", key: item.key, video: song.key)
            } else {
                push(.playlist(item))
            }
        }
    }

    func retry() {
        if let albumID, let album = suggestions.first(where: { $0.id == albumID }) {
            current.albumID = nil
            toggleAlbum(album)
        } else {
            load()
        }
    }

    func loadMore() {
        if canLoadMore { load() }
    }

    private func load() {
        cancel()
        current.retry = false
        current.status = "Loading…"
        switch current.page {
        case .library: request("library")
        case .playlist(let item): request("playlist", key: item.key)
        case .destinations(let song): request("destinations", video: song.key)
        case .artist(let item): fetch { try await self.artistLookup(item.key) }
        case .album(let item): fetch { try await self.lookup(item.key, true) }
        case .search(let value):
            current.status = ""
            fetch {
                try await Task.sleep(for: .milliseconds(350))
                try Task.checkCancellation()
                self.current.status = "Searching…"
                return try await self.lookup(value, false)
            }
        }
    }

    private func fetch(_ operation: @escaping @MainActor () async throws -> [MusicItem]) {
        current.loading = true
        pending = Task {
            defer { if !Task.isCancelled { current.loading = false } }
            do {
                let entries = try await operation()
                try Task.checkCancellation()
                if albumID != nil { current.tracks = entries }
                else { current.items = entries }
                current.status = entries.isEmpty ? "No results." : ""
            } catch {
                if !Task.isCancelled {
                    current.status = "Results unavailable."
                    current.retry = true
                }
            }
        }
    }

    func toggleAlbum(_ album: MusicItem) {
        cancel()
        current.tracks = []
        current.selection = suggestions.firstIndex(of: album)
        current.status = ""
        current.retry = false
        current.loading = false
        current.albumID = albumID == album.id ? nil : album.id
        guard albumID != nil else { return }
        current.status = "Loading tracks…"
        fetch { try await self.lookup(album.key, true) }
    }

    func move(_ step: Int) {
        let count = rows.count
        guard count > 0 else { return }
        let next = (selection ?? (step == 1 ? -1 : count)) + step
        current.selection = next < 0 ? nil : min(next, count - 1)
    }

    private func request(_ operation: String, key: String = "", video: String = "") {
        let id = UUID().uuidString
        current.loading = true
        waiting = id
        current.status = operation == "add" ? "Saving…" : "Loading…"
        let message = ["id": id, "operation": operation, "key": key, "video": video, "more": current.more ?? ""]
        guard let bytes = try? JSONEncoder().encode(message) else { return }
        send?("catalog:" + String(decoding: bytes, as: UTF8.self))
        pending = Task {
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, waiting == id else { return }
            current.status = savingTo == nil ? "Connect YouTube Music in Edge." : "Save unconfirmed. Check in Edge."
            current.retry = savingTo == nil
            current.loading = false
            cancel()
        }
    }

    private struct Reply: Decodable {
        struct Item: Decodable {
            let key: String, title: String, subtitle: String
            let alreadySaved: Bool?
        }
        let id: String
        let error: String?
        let items: [Item]?
        let more: String?
        let saved: Bool?
    }

    func receive(_ json: String?) {
        guard waiting != nil, let json,
              let response = try? JSONDecoder().decode(Reply.self, from: Data(json.utf8)),
              response.id == waiting else { return }
        current.loading = false
        let destination = savingTo
        cancel()
        if let error = response.error {
            current.status = error
            current.retry = destination == nil
        } else if response.saved == true, let destination, case .destinations(let song) = current.page {
            back()
            current.status = "Saved “\(song.title)” to “\(destination.title)”."
        } else if let items = response.items {
            let kind: MusicItem.Kind
            var list: String?
            // A playlist's browse ID is its list ID behind a "VL" prefix.
            if case .playlist(let page) = current.page {
                kind = .song
                list = String(page.key.dropFirst(2))
            } else { kind = .playlist }
            current.items += items.compactMap {
                guard $0.key.range(of: #"^[a-zA-Z0-9_-]{1,128}$"#, options: .regularExpression) != nil else { return nil }
                return MusicItem(kind: kind, key: $0.key, title: $0.title, subtitle: $0.subtitle,
                                 alreadySaved: $0.alreadySaved == true, list: list)
            }
            current.more = response.more
            current.status = suggestions.isEmpty ? "Nothing here yet." : ""
        }
    }
}
