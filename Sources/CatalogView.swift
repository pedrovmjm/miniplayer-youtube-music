import SwiftUI

private struct SongActions: View {
    @ObservedObject var player: Player
    @ObservedObject var results: SearchResults
    let song: MusicItem
    let radio: Bool

    var body: some View {
        Button("Add to Playlist…") { results.destinations(song) }.disabled(!player.hasTab)
        Button("Copy Song Link") {
            guard let link = song.destination else { return }
            NSPasteboard.general.clearContents()
            results.feedback(NSPasteboard.general.setString(link.absoluteString, forType: .string)
                             ? "Copied link for “\(song.title)”." : "Could not copy song link.")
        }
        Button("Start Radio") { player.send("radio:" + song.key) }.disabled(!radio)
        if let artistID = song.artistID {
            Button("View Artist") { results.openArtist(id: artistID, title: song.subtitle) }
        }
    }
}

struct TrackActions: View {
    @ObservedObject var player: Player
    @ObservedObject var results: SearchResults

    var body: some View {
        Menu {
            if let track = player.track, !track.videoID.isEmpty {
                SongActions(player: player, results: results,
                            song: MusicItem(kind: .song, key: track.videoID, title: track.title,
                                            subtitle: track.artist, artistID: track.artistID),
                            radio: track.canRadio)
            }
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: 22, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(player.track?.videoID.isEmpty != false)
        .accessibilityLabel("Track actions")
        .help("Track actions")
    }
}

struct CatalogView: View {
    @ObservedObject var player: Player
    @ObservedObject var results: SearchResults
    var focused: FocusState<Bool>.Binding
    @Environment(\.colorSchemeContrast) private var contrast
    private var searchText: String { player.query.trimmingCharacters(in: .whitespacesAndNewlines) }


    private func search() {
        if focused.wrappedValue, let index = results.selection, results.rows.indices.contains(index) {
            choose(results.rows[index].item, at: index)
            return
        }
        guard !searchText.isEmpty else { return }
        results.dismiss()
        var url = URLComponents(string: "https://music.youtube.com/search")
        url?.queryItems = [URLQueryItem(name: "q", value: searchText)]
        if let url = url?.url { player.openInEdge(url) }
    }

    private func choose(_ item: MusicItem, at index: Int) {
        if item.kind == .song, player.track == nil, let link = item.playback {
            player.openInEdge(link)
        } else {
            results.choose(item, at: index)
        }
        focused.wrappedValue = true
    }

    var body: some View {
        VStack(spacing: 13) {
            navigation
            if results.height > 0 { resultList }
        }
        .background {
            // A text field can keep focus while navigating results with the arrows.
            Button("Add selected song to playlist") { results.selectedDestinations() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!player.hasTab || !results.canAddSelection)
                .hidden()
        }
        .onChange(of: player.query) { results.update(player.query) }
        .onChange(of: results.title) { focused.wrappedValue = true }
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                TextField("Search for a song or artist", text: $player.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityLabel("Search YouTube Music for a song, artist, album or playlist")
                    .focused(focused)
                    .onSubmit(search)
                Button(action: search) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 24, height: 26)
                }
                .buttonStyle(.plain)
                .focusable()
                .disabled(searchText.isEmpty)
                .accessibilityLabel("Search YouTube Music")
            }
            .padding(.horizontal, 10)
            .frame(height: 33)
            .background(.primary.opacity(0.08), in: Capsule())
            .overlay {
                Capsule().strokeBorder(.primary.opacity(focused.wrappedValue ? 1 : contrast == .increased ? 0.7 : 0),
                                       lineWidth: 2).allowsHitTesting(false)
            }
            Button {
                player.openInEdge(URL(string: "https://music.youtube.com/")!)
            } label: {
                Image(systemName: "house").frame(width: 27, height: 32)
            }.accessibilityLabel("Home").help("Home")
            Button {
                results.library()
                focused.wrappedValue = true
            } label: {
                Image(systemName: "music.note.list").frame(width: 27, height: 32)
            }.accessibilityLabel("Library").help("Library")
        }
        .buttonStyle(.plain)
    }

    private func icon(_ item: MusicItem) -> String {
        switch item.kind {
        case .album: return "square.stack"
        case .artist: return "person"
        case .playlist: return "music.note.list"
        case .song: return "music.note"
        }
    }

    private func rowButton(_ row: SearchResults.Row, index: Int) -> some View {
        let selected = results.selection == index
        let item = row.item
        let current = item.kind == .song && player.track?.videoID == item.key
        let expanded = results.albumID == item.id
        return Button { choose(item, at: index) } label: {
            HStack(spacing: 8) {
                if let number = row.number {
                    Text(String(number)).monospacedDigit().frame(width: 26)
                } else {
                    Image(systemName: icon(item)).frame(width: 20)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(item.subtitle.isEmpty ? item.kind.rawValue : item.subtitle)
                        .font(.system(size: 11)).lineLimit(1)
                }
                Spacer(minLength: 3)
                if current { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                if item.kind == .album { Image(systemName: expanded ? "chevron.up" : "chevron.down") }
            }
            .padding(.leading, row.number == nil ? 8 : 22)
            .padding(.trailing, 8)
            .frame(height: 38)
            .background(.primary.opacity(selected ? 0.22 : current ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .accessibilityLabel(Text([item.kind.rawValue, item.title, item.subtitle].joined(separator: ", ")))
        .accessibilityValue(Text(current ? "Current track" : item.kind == .album ? (expanded ? "Expanded" : "Collapsed") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityActions {
            if item.kind == .song {
                Button("Add to Playlist…") { results.destinations(item) }.disabled(!player.hasTab)
            }
        }
        .contextMenu {
            if item.kind == .song {
                SongActions(player: player, results: results, song: item, radio: player.track != nil && !item.key.isEmpty)
            }
        }
    }

    private var playButton: some View {
        Button {
            results.play()
            focused.wrappedValue = true
        } label: {
            Image(systemName: "play.fill").frame(width: 27, height: 30)
        }
        .buttonStyle(.plain)
        .focusable()
        .accessibilityLabel("Play all tracks")
        .help("Play all tracks")
    }

    private var resultList: some View {
        let rows = results.rows
        return VStack(spacing: 0) {
            if results.canGoBack {
                HStack {
                    Button {
                        results.back()
                        focused.wrappedValue = true
                    } label: {
                        Label("Back", systemImage: "chevron.backward")
                    }.keyboardShortcut("[", modifiers: .command)
                    Text(results.title).font(.headline).lineLimit(1)
                    Spacer()
                    // An album expanded inside another page has its button on its own row.
                    if results.albumID == nil && results.playAll != nil { playButton }
                }.frame(height: 30)
            }
            if !rows.isEmpty {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                HStack(spacing: 0) {
                                    rowButton(row, index: index)
                                    if results.albumID == row.item.id && results.playAll != nil { playButton }
                                }.id(row.id)
                            }
                        }.scrollTargetLayout()
                    }
                    .scrollPosition(id: $results.scrollID, anchor: .top)
                    .onAppear { if let id = results.scrollID { reader.scrollTo(id, anchor: .top) } }
                    .onChange(of: results.selection) {
                        if let index = results.selection, rows.indices.contains(index) {
                            reader.scrollTo(rows[index].id)
                        }
                    }
                }
            }
            if results.canLoadMore {
                Button("Load More") { results.loadMore() }.frame(height: 28)
            }
            if !results.status.isEmpty {
                HStack {
                    Text(results.status).font(.system(size: 11)).lineLimit(2).help(results.status)
                    if results.canRetry { Button("Retry") { results.retry() } }
                    Button { results.dismiss() } label: { Image(systemName: "xmark.circle") }.accessibilityLabel("Dismiss results")
                }.frame(height: 32)
            }
        }
        .frame(height: results.height)
    }
}
