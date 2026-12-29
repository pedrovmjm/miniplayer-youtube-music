import SwiftUI

/// Three hover controls sit side by side inside the bubble at every diameter.
func bubbleControlSize(_ diameter: CGFloat) -> CGSize {
    CGSize(width: min(34, ((diameter - 4) / 3).rounded(.down)), height: min(34, max(24, diameter * 0.4)))
}

struct PlayerView: View {
    @ObservedObject var player: Player
    @ObservedObject var results: SearchResults
    @ObservedObject var prefs = Preferences.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var searchFocused: Bool
    @FocusState private var modeFocused: Bool
    @ViewValue private var hovering = false
    @ViewValue private var cover: NSImage?
    @ViewValue private var restoreSearch = false
    @ViewValue private var scrubbing: Double?
    @ViewValue private var changingVolume: Double?
    @ViewValue private var seeking = false
    @ViewValue private var adjusting = false
    private var track: Track? { player.track }
    private var expanded: Bool { player.mode == .expanded }
    private var playing: Bool { track?.playing == true }
    private var animation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.18) }
    private var summary: String {
        guard let track else { return player.problem ?? "Open setup" }
        return [track.title, track.artist, playing ? "Playing" : "Paused"].joined(separator: ", ")
    }

    var body: some View {
        Group {
            if player.mode == .bubble { bubble }
            else { panel }
        }
        .tint(prefs.accent)
        .preferredColorScheme(prefs.theme.colorScheme)
        .animation(animation, value: player.mode)
        .task(id: track?.artwork) {
            let url = track?.artwork
            prefs.updateAccent(nil)
            withAnimation(animation) { cover = nil }
            guard let url, let (data, _) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled, track?.artwork == url, let image = NSImage(data: data) else { return }
            withAnimation(animation) { cover = image }
            prefs.updateAccent(image)
        }
        .onChange(of: results.height) { player.resizePanel?() }
        .onChange(of: player.focusRequest) {
            if player.mode == .bubble { modeFocused = true } else { searchFocused = true }
        }
        .onChange(of: player.mode) { before, after in
            hovering = false
            if before != .bubble { restoreSearch = searchFocused || results.height > 0 }
            searchFocused = after != .bubble && restoreSearch
            modeFocused = !searchFocused
        }
        .onChange(of: track?.videoID) { scrubbing = nil; changingVolume = nil }
        .onExitCommand {
            if results.height > 0 { results.dismiss(); searchFocused = true }
            else { searchFocused = false; modeFocused = false; player.leavePanel?() }
        }
        .alert("Could not open Edge", isPresented: $player.navigationError) {
            Button("OK", role: .cancel) {}
        }
    }

    private func artwork(_ size: CGFloat) -> some View {
        ZStack {
            Color.secondary.opacity(0.15)
            if let cover {
                Image(nsImage: cover).resizable().scaledToFill().id(ObjectIdentifier(cover)).transition(.opacity)
            } else {
                Image(systemName: "music.note").font(.system(size: size * 0.32)).foregroundStyle(prefs.accent)
            }
        }.frame(width: size, height: size).clipped().accessibilityHidden(true)
    }

    /// Sound bars that move while music plays and rest under Reduce Motion.
    private var signal: some View {
        TimelineView(.animation(minimumInterval: 0.055, paused: !playing || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4) { index in
                    let peak = playing && !reduceMotion
                        ? abs(sin(time * (3 + Double(index)) + Double(index) * 0.9))
                        : [0.32, 0.76, 0.92, 0.45][index]
                    Capsule().fill(prefs.accent).frame(width: 2, height: 3 + 9 * peak)
                }
            }.frame(width: 15, height: 14)
        }.accessibilityHidden(true)
    }

    private func bubbleMenu() -> NSMenu {
        let menu = NSMenu()
        for (name, action) in [("Open Mini", #selector(BubbleMenu.mini)),
                               ("Expand", #selector(BubbleMenu.expand)),
                               ("Settings…", #selector(BubbleMenu.settings))] {
            let item = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
            item.target = BubbleMenu.shared
        }
        BubbleMenu.shared.player = player
        return menu
    }

    private var bubble: some View {
        let size = prefs.bubbleSize
        return ZStack {
            artwork(size).clipShape(Circle())
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let track, prefs.showProgress, track.duration > 0 {
                    Circle().trim(from: 0, to: track.elapsed(at: context.date) / track.duration)
                        .stroke(prefs.accent, lineWidth: 3).rotationEffect(.degrees(-90)).padding(2)
                }
            }.allowsHitTesting(false)
            if prefs.showStatus, track != nil {
                Group {
                    if playing { signal }
                    else { Image(systemName: "pause.fill").font(.caption.bold()) }
                }.padding(5).background(.black.opacity(0.85), in: Circle())
                    .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .accessibilityHidden(true)
            }
            DragSurface(onClick: player.toggleCollapsed, onScroll: player.adjustVolume, menu: bubbleMenu)
                .accessibilityHidden(true)
            Button(action: player.toggleCollapsed) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10))
                    .frame(width: 23, height: 23).background(.black.opacity(0.8), in: Circle()).foregroundStyle(.white)
            }.buttonStyle(.plain).focusable().focused($modeFocused)
                .accessibilityLabel("Expand miniplayer").accessibilityValue(summary)
                .accessibilityAction(named: "Move left") { player.movePanel?(-24, 0) }
                .accessibilityAction(named: "Move right") { player.movePanel?(24, 0) }
                .accessibilityAction(named: "Move up") { player.movePanel?(0, 24) }
                .accessibilityAction(named: "Move down") { player.movePanel?(0, -24) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            if hovering && prefs.hover {
                HStack(spacing: 0) { previous; toggle; next }
                    .font(.system(size: max(9, bubbleControlSize(size).width * 0.45))).buttonStyle(.plain)
                    .background(.black.opacity(0.86), in: Capsule()).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: 27, style: .continuous)
        if contrast == .increased || reduceTransparency || !prefs.glass {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.7)).allowsHitTesting(false) }
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }

    private var content: some View {
        VStack(spacing: 9) {
            HStack(spacing: 9) {
                Button { player.setMode(expanded ? .mini : .expanded) } label: {
                    artwork(expanded ? 96 : 56).clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(alignment: .bottomTrailing) {
                            if playing {
                                signal.padding(4).background(.black.opacity(0.75), in: Capsule()).padding(3)
                            }
                        }
                }.accessibilityLabel(expanded ? "Return to mini player" : "Expand player")
                    // The surface tells a click from a drag. The button stays for keyboard and VoiceOver.
                    .overlay { DragSurface(onClick: { player.setMode(expanded ? .mini : .expanded) }).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 3) {
                    if let track {
                        Text(track.title).font(.headline).lineLimit(expanded ? 2 : 1)
                            .overlay { DragSurface().accessibilityHidden(true) }
                        Button(track.artist) { results.openArtist(id: track.artistID, title: track.artist) }
                            .disabled(track.artist.isEmpty).lineLimit(1).foregroundStyle(.secondary)
                        if expanded, let album = track.albumTitle, !album.isEmpty {
                            Button(album) { results.openAlbum(id: track.albumID, title: album) }.lineLimit(1)
                        }
                    } else {
                        Button(player.problem ?? player.setup.summary) { player.openSetup() }
                            .font(.callout).multilineTextAlignment(.leading).lineLimit(3)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                TrackActions(player: player, results: results)
                icon(expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                     expanded ? "Return to mini player" : "Expand player") { player.setMode(expanded ? .mini : .expanded) }
                icon("minus", "Collapse to bubble", player.toggleCollapsed).focused($modeFocused)
            }
            timeline
            // Equal flexible sides keep the transport buttons centered.
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    like
                    if expanded { orderButtons }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    previous
                    toggle.background(prefs.accent.opacity(0.23), in: Circle())
                    next
                }.font(.system(size: 18, weight: .semibold))
                volume.frame(maxWidth: .infinity, alignment: .trailing)
            }.font(.system(size: 15, weight: .semibold)).frame(height: 40)
            CatalogView(player: player, results: results, focused: $searchFocused)
            if expanded && results.height == 0 { details }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18).padding(.vertical, 13)
        .frame(width: player.panelSize.width, height: player.panelSize.height, alignment: .top)
        // Whatever no control covers moves the window.
        .background(DragSurface().accessibilityHidden(true))
    }

    private func icon(_ symbol: String, _ label: String, size: CGSize = CGSize(width: 26, height: 26),
                      _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).contentTransition(.symbolEffect(.replace))
                .frame(minWidth: size.width, minHeight: size.height).contentShape(Rectangle())
        }
            .buttonStyle(PressStyle()).animation(animation, value: symbol)
            .focusable().focusEffectDisabled().accessibilityLabel(label).help(label)
    }

    private func transportSize(_ side: CGFloat) -> CGSize {
        player.mode == .bubble ? bubbleControlSize(prefs.bubbleSize) : CGSize(width: side, height: side)
    }
    private var previous: some View {
        icon("backward.end.fill", "Previous track", size: transportSize(34)) { player.send("previous") }
            .disabled(track?.canPrevious != true)
    }
    private var next: some View {
        icon("forward.end.fill", "Next track", size: transportSize(34)) { player.send("next") }
            .disabled(track?.canNext != true)
    }
    private var toggle: some View {
        icon(playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play", size: transportSize(40)) { player.send("toggle") }
            .disabled(track?.canToggle != true)
    }
    private var like: some View {
        let liked = track?.liked == true
        return icon(liked ? "heart.fill" : "heart", liked ? "Unlike" : "Like") { player.send("like") }
            .foregroundStyle(liked ? prefs.accent : .primary)
            .disabled(track?.liked == nil || track?.videoID.isEmpty != false)
    }

    private var orderButtons: some View {
        Group {
            icon("shuffle", "Shuffle") { player.send("shuffle") }
                .foregroundStyle(track?.shuffle == true ? prefs.accent : .primary)
                .accessibilityValue(track?.shuffle == true ? "On" : "Off").disabled(track?.shuffle == nil)
            icon(track?.repeatMode == "one" ? "repeat.1" : "repeat", "Repeat") { player.send("repeat") }
                .foregroundStyle(track?.repeatMode == "off" ? Color.primary : prefs.accent)
                .accessibilityValue(track?.repeatMode ?? "Unavailable").disabled(track?.repeatMode == nil)
        }
    }

    private var volume: some View {
        icon(track?.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill", "Volume", player.requestVolume)
            .disabled(track?.volume == nil)
            .popover(isPresented: $player.volumeOpen) {
                HStack {
                    icon(track?.muted == true ? "speaker.fill" : "speaker.slash.fill",
                         track?.muted == true ? "Unmute" : "Mute") { player.send("mute") }
                    Slider(value: Binding(get: { changingVolume ?? track?.volume ?? 0 },
                                          set: { value in
                                              if adjusting { changingVolume = value }
                                              else { player.send("volume:" + String(value)) }
                                          }), in: 0...1, step: 0.05) { editing in
                        adjusting = editing
                        if !editing, let level = changingVolume {
                            player.send("volume:" + String(level))
                            changingVolume = nil
                        }
                    }.accessibilityLabel("Player volume").frame(width: 135)
                }.padding().disabled(track?.volume == nil)
            }
    }

    private var timeline: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let duration = track?.duration ?? 0
            let elapsed = scrubbing ?? track?.elapsed(at: context.date) ?? 0
            HStack {
                Text(clockText(elapsed))
                Slider(value: Binding(get: { elapsed }, set: { value in
                    if seeking { scrubbing = value }
                    else { player.send("seek:" + String(value)) }
                }),
                       in: 0...max(duration, 1)) { editing in
                    seeking = editing
                    if !editing, let seconds = scrubbing {
                        player.send("seek:" + String(seconds))
                        scrubbing = nil
                    }
                }.disabled(track?.canSeek != true)
                    .accessibilityLabel("Playback position")
                    .accessibilityValue(clockText(elapsed) + " of " + clockText(duration))
                Text(duration == 0 ? "–:––" : clockText(duration))
            }.font(.caption.monospacedDigit()).frame(height: 20)
        }
    }

    private var details: some View {
        VStack(spacing: 10) {
            Picker("Show", selection: $player.page) {
                ForEach(DetailPage.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().pickerStyle(.segmented)
            if player.page == .queue {
                if let queue = track?.queue, !queue.isEmpty {
                    ScrollView {
                        LazyVStack {
                            ForEach(queue) { entry in
                                Button { player.send("queue:" + entry.id) } label: {
                                    HStack {
                                        AsyncImage(url: artworkURL(entry.artwork)) { phase in
                                            if let image = phase.image { image.resizable().scaledToFill() }
                                            else { Image(systemName: "music.note").foregroundStyle(.secondary) }
                                        }.frame(width: 34, height: 34).clipped()
                                        VStack(alignment: .leading) {
                                            Text(entry.title).bold().lineLimit(1)
                                            Text(entry.artist).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                        if let duration = entry.duration, duration > 0 { Text(clockText(duration)) }
                                        if entry.current { Image(systemName: "checkmark.circle.fill") }
                                    }.padding(5).contentShape(Rectangle())
                                        .background(entry.current ? prefs.accent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                }.accessibilityValue(entry.current ? "Current track" : "")
                            }
                        }
                    }
                } else { Text("Queue is empty.").frame(maxHeight: .infinity) }
            } else if let track, !track.lyrics.isEmpty {
                LyricsView(track: track).id(track.videoID + track.title)
            } else { Text("No lyrics available.").frame(maxHeight: .infinity) }
        }
    }
}

/// Highlights on hover and dips on press, so a click is felt before Edge answers.
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @ViewValue private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let active = enabled && (hovering || focused || configuration.isPressed)
            configuration.label
                .background {
                    Circle().fill(.tint.opacity(active ? 0.22 : 0))
                        .overlay { Circle().strokeBorder(.tint, lineWidth: 1.5).opacity(focused ? 1 : 0) }
                        .scaleEffect(active || reduceMotion ? 1 : 0.5)
                        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.55), value: active)
                }
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.84 : 1)
                .opacity(enabled ? 1 : 0.35)
                .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

private func clockText(_ seconds: Double) -> String {
    let total = Int(min(3599999, max(0, seconds)))
    return String(format: "%d:%02d", total / 60, total % 60)
}

private struct LyricsView: View {
    let track: Track
    @ViewValue private var follow = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let active = track.lyricIndex(at: context.date)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(track.lyrics.indices, id: \.self) { index in
                            Text(track.lyrics[index].text).font(.title3.bold())
                                .foregroundStyle(index == active ? .primary : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).id(index)
                        }
                    }
                }
                .background(ScrollObserver { follow = false })
                .onChange(of: active, initial: true) {
                    if follow, let active { reader.scrollTo(active, anchor: .center) }
                }
                if !follow, let active {
                    Button("Follow current line") { follow = true; reader.scrollTo(active, anchor: .center) }
                }
            }
        }
    }
}

@MainActor
private final class BubbleMenu: NSObject {
    static let shared = BubbleMenu()
    weak var player: Player?
    @objc func mini() { player?.setMode(.mini) }
    @objc func expand() { player?.setMode(.expanded) }
    @objc func settings() { player?.openSettings?() }
}

private struct ScrollObserver: NSViewRepresentable {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    func makeNSView(context: Context) -> Observer { Observer() }
    func updateNSView(_ view: Observer, context: Context) { view.action = action }
    final class Observer: NSView {
        var action: (() -> Void)?
        var monitor: Any?
        override func viewDidMoveToWindow() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                if let self, event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) {
                    action?()
                }
                return event
            }
        }
    }
}
