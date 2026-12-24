import Combine
import Foundation

struct MusicItem: Identifiable, Equatable {
    enum Kind: String { case song = "Song", artist = "Artist", album = "Album" }
    let kind: Kind
    let key: String
    let title: String
    let subtitle: String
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
}

// Read metadata only. Keep changes to the website's response format local to this parser.
enum MusicResults {
    typealias Object = [String: Any]

    private static func runs(_ column: Object) -> [Object] {
        let renderer = column["musicResponsiveListItemFlexColumnRenderer"] as? Object
        let text = renderer?["text"] as? Object
        return text?["runs"] as? [Object] ?? []
    }

    private static func item(_ row: Object) -> MusicItem? {
        guard let columns = row["flexColumns"] as? [Object], let first = columns.first,
              let title = runs(first).first?["text"] as? String, !title.isEmpty else { return nil }
        let byline = columns.dropFirst().first.map(runs) ?? []
        let artist = byline.first { run in
            let link = run["navigationEndpoint"] as? Object
            let browse = link?["browseEndpoint"] as? Object
            return (browse?["browseId"] as? String)?.hasPrefix("UC") == true
        }?["text"] as? String
        let subtitle = artist ?? byline.compactMap { $0["text"] as? String }.joined()
        let endpoint = row["navigationEndpoint"] as? Object ?? runs(first).first?["navigationEndpoint"] as? Object
        let browse = endpoint?["browseEndpoint"] as? Object
        let watch = endpoint?["watchEndpoint"] as? Object
        let data = row["playlistItemData"] as? Object
        let kind: MusicItem.Kind
        let key: String
        if let id = browse?["browseId"] as? String, id.hasPrefix("MPRE") {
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
        return MusicItem(kind: kind, key: key, title: title, subtitle: subtitle)
    }

    static func parse(_ data: Data, album: Bool) throws -> [MusicItem] {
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
                if let entry = item(row), album ? entry.kind == .song : seen.insert(entry.id).inserted {
                    results.append(entry)
                }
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
        if album { return results }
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

    func lookup(_ value: String, album: Bool = false) async throws -> [MusicItem] {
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
        let path = album ? "browse" : "search"
        let params: [String: Any] = ["context": ["client": client], album ? "browseId" : "query": value]
        let data = try await load(origin.appendingPathComponent("youtubei/v1/" + path), body: params)
        return try MusicResults.parse(data, album: album)
    }
}

@MainActor
final class SearchResults: ObservableObject {
    typealias Lookup = @Sendable (String, Bool) async throws -> [MusicItem]
    private let lookup: Lookup

    nonisolated init(lookup: Lookup? = nil) {
        let catalog = MusicCatalog()
        self.lookup = lookup ?? { value, album in try await catalog.lookup(value, album: album) }
    }

    @Published private(set) var suggestions: [MusicItem] = []
    @Published private(set) var albumID: String?
    @Published private(set) var tracks: [MusicItem] = []
    @Published private(set) var status = ""
    @Published private(set) var selection: Int?
    private(set) var pending: Task<Void, Never>?

    struct Row: Identifiable {
        let item: MusicItem
        let number: Int?
        var id: String { number.map { "track-\($0)" } ?? item.id }
    }

    var rows: [Row] {
        suggestions.flatMap { item -> [Row] in
            var entries = [Row(item: item, number: nil)]
            if item.id == albumID {
                entries += tracks.enumerated().map { Row(item: $0.element, number: $0.offset + 1) }
            }
            return entries
        }
    }

    var height: CGFloat {
        let count = suggestions.count + tracks.count
        return CGFloat(min(count, 6) * 39 + (status.isEmpty ? 0 : 28))
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        suggestions = []
        tracks = []
        albumID = nil
        selection = nil
        status = ""
    }

    func update(_ text: String) {
        dismiss()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2 else { return }
        pending = Task {
            do {
                try await Task.sleep(for: .milliseconds(350))
                status = "Searching…"
                let matches = try await lookup(value, false)
                try Task.checkCancellation()
                suggestions = matches
                status = matches.isEmpty ? "No suggestions. Press Return to search in Edge." : ""
            } catch {
                if !Task.isCancelled { status = "Suggestions unavailable. Return searches in Edge." }
            }
        }
    }

    func toggleAlbum(_ album: MusicItem) {
        pending?.cancel()
        tracks = []
        selection = suggestions.firstIndex(of: album)
        status = ""
        albumID = albumID == album.id ? nil : album.id
        guard albumID != nil else { return }
        status = "Loading tracks…"
        pending = Task {
            do {
                let entries = try await lookup(album.key, true)
                try Task.checkCancellation()
                tracks = entries
                status = entries.isEmpty ? "No tracks found." : ""
            } catch {
                if !Task.isCancelled { status = "Tracks unavailable. Collapse and reopen to retry." }
            }
        }
    }

    func move(_ step: Int) {
        let count = rows.count
        guard count > 0 else { return }
        let next = (selection ?? (step == 1 ? -1 : count)) + step
        selection = next < 0 ? nil : min(next, count - 1)
    }
}
