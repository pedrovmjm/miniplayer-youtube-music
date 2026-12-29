import SwiftUI
import ImageIO
import UniformTypeIdentifiers

// Render the production view using synthetic metadata, with no listener, credentials or media.
@main
struct Preview {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        let titles = ["Fifth Street", "Copper Sky", "Second Crossing", "Low Tide", "Rooftop Garden"]
        let songs = titles.enumerated().map { index, name in
            MusicItem(kind: .song, key: "demo_\(index)", title: name, subtitle: "Demo Artist")
        }
        let results = SearchResults(lookup: { _, _ in songs })
        let player = Player(bridge: Bridge(pairing: Pairing(persistent: false)), results: results)
        let defaults = UserDefaults(suiteName: "preview.render")!
        let prefs = Preferences(defaults: defaults)
        prefs.options.glass = false
        prefs.options.theme = .dark
        defer { defaults.removePersistentDomain(forName: "preview.render") }
        let queue: [[String: Any]] = songs.enumerated().map { index, song in
            ["id": song.key, "title": song.title, "artist": song.subtitle, "duration": 170 + index * 10, "current": index == 0]
        }
        let report: [String: Any] = [
            "tab": 1, "title": titles[0], "artist": "Demo Artist", "albumTitle": "City Studies",
            "videoID": songs[0].key, "playing": false, "position": 64, "duration": 170,
            "canToggle": true, "canNext": true, "canPrevious": true, "liked": true,
            "canSeek": true, "canVolume": true, "volume": 0.6, "shuffle": false, "repeatMode": "all", "queue": queue
        ]
        _ = player.report(try! JSONDecoder().decode(PlayerReport.self, from: JSONSerialization.data(withJSONObject: report)))
        let folder = URL(fileURLWithPath: "docs")
        let movie = CGImageDestinationCreateWithURL(folder.appendingPathComponent("demo.gif") as CFURL,
                                                   UTType.gif.identifier as CFString, 6, nil)!
        CGImageDestinationSetProperties(movie, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        func capture(_ mode: PlayerMode, _ name: String? = nil) {
            player.setMode(mode)
            let view = PlayerView(player: player, results: results, prefs: prefs)
                .environment(\.colorScheme, .dark)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: player.panelSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.isOpaque = false
            window.backgroundColor = .windowBackgroundColor
            let host = NSHostingView(rootView: view)
            window.contentView = host
            window.setContentSize(player.panelSize)
            host.layoutSubtreeIfNeeded()
            window.display()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let raw = bitmap.cgImage!
            let surface = CGContext(data: nil, width: raw.width, height: raw.height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            surface.setFillColor(gray: 0.13, alpha: 1)
            let rect = CGRect(x: 0, y: 0, width: raw.width, height: raw.height)
            surface.fill(rect)
            surface.draw(raw, in: rect)
            let snapshot = surface.makeImage()!
            if let name {
                let image = NSBitmapImageRep(cgImage: snapshot)
                try! image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
            }
            let canvas = ImageRenderer(content: Image(decorative: snapshot, scale: CGFloat(snapshot.width) / player.panelSize.width).frame(width: 414, height: 608).background(Color(white: 0.09)))
            let settings = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.6]]
            CGImageDestinationAddImage(movie, canvas.cgImage!, settings as CFDictionary)
        }
        capture(.bubble, "bubble")
        capture(.mini, "mini")
        capture(.expanded, "queue")
        player.query = "City"
        results.update("City")
        RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        precondition(!results.rows.isEmpty)
        capture(.mini, "search")
        results.dismiss()
        capture(.expanded)
        capture(.bubble)
        precondition(CGImageDestinationFinalize(movie))
    }
}
