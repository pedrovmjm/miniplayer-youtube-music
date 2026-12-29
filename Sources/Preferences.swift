import AppKit
import Carbon.HIToolbox
import SwiftUI

// Avoid the SDK 27 State macro when using standalone command-line tools.
typealias ViewValue<Value> = SwiftUI.State<Value>

enum PlayerMode: String, Codable { case bubble, mini, expanded }

let miniPanelSize = NSSize(width: 358, height: 204)
let expandedPanelSize = NSSize(width: 390, height: 568)
var compactPanelSize: NSSize {
    let size = Preferences.shared.bubbleSize
    return NSSize(width: size, height: size)
}

struct Placement: Codable {
    let mode: PlayerMode
    let frame: CGRect
    let visibleFrame: CGRect
    let bubbleSize: CGFloat

    static func clamp(_ frame: CGRect, to bounds: CGRect, snap: CGFloat = 0) -> CGRect {
        func fit(_ start: CGFloat, _ minimum: CGFloat, _ maximum: CGFloat) -> CGFloat {
            if maximum <= minimum || start <= minimum + snap { return minimum }
            if start >= maximum - snap { return maximum }
            return start
        }
        return CGRect(x: fit(frame.minX, bounds.minX, bounds.maxX - frame.width),
                      y: fit(frame.minY, bounds.minY, bounds.maxY - frame.height),
                      width: min(frame.width, bounds.width), height: min(frame.height, bounds.height))
    }

    // Keep offsets from the nearest edges in AppKit points even when display scales differ.
    func restore(size: CGSize, in bounds: CGRect) -> CGRect {
        let left = frame.minX - visibleFrame.minX
        let right = visibleFrame.maxX - frame.maxX
        let bottom = frame.minY - visibleFrame.minY
        let top = visibleFrame.maxY - frame.maxY
        let x = left < right ? bounds.minX + left : bounds.maxX - right - size.width
        let y = bottom < top ? bounds.minY + bottom : bounds.maxY - top - size.height
        return Self.clamp(CGRect(origin: CGPoint(x: x, y: y), size: size), to: bounds)
    }
}

enum Shortcut: String, CaseIterable, Codable {
    case focus = "Focus player"
    case show = "Show or hide"
    case expand = "Expand or collapse"
    case search = "Search"
    case like = "Like or unlike"
    case volume = "Volume"
    case queue = "Up Next"
    case playPause = "Play or pause"
    case next = "Next track"
    case previous = "Previous track"

    // Playback shortcuts go straight to the player, so they leave a hidden panel hidden.
    var playbackCommand: String? {
        switch self {
        case .playPause: "toggle"
        case .next: "next"
        case .previous: "previous"
        default: nil
        }
    }
}

struct BindingKey: Codable, Equatable {
    let code: UInt32
    let flags: UInt32
    let name: String

    static let standard: [Shortcut: BindingKey] = [
        .focus: BindingKey(code: UInt32(kVK_ANSI_M), flags: UInt32(controlKey | optionKey | cmdKey), name: "⌃⌥⌘M")
    ]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.flags == rhs.flags && lhs.code == rhs.code
    }
}

struct SleepCountdown {
    private(set) var end: Date?

    mutating func start(minutes: Int, now: Date = Date()) {
        end = now.addingTimeInterval(Double(minutes) * 60)
    }

    mutating func cancel() { end = nil }

    mutating func tick(now: Date = Date(), playing: Bool?) -> Bool {
        guard let end, now >= end else { return false }
        cancel()
        return playing == true
    }
}

final class Preferences: ObservableObject {
    static let shared = Preferences()

    enum Theme: String, Codable, CaseIterable {
        case dark, light, system
        var colorScheme: ColorScheme? {
            switch self {
            case .dark: .dark
            case .light: .light
            case .system: nil
            }
        }
    }

    struct Options: Codable {
        var theme = Theme.dark
        var glass = true
        var artworkAccent = false
        var bubbleSize: CGFloat = 64
        var activeOpacity = 1.0
        var inactiveOpacity = 1.0
        var showProgress = true
        var showStatus = true
        var hover = true
        var expandOnHover = false
        var onTop = true
        var allSpaces = true
        var hideInFullScreen = false
        var collapseDelay = 0
        var preferredDisplay = ""
    }

    private let defaults: UserDefaults
    @Published var options: Options { didSet { save(options, key: "options") } }
    @Published var bindings: [Shortcut: BindingKey] { didSet { save(bindings, key: "bindings") } }
    @Published private var coverColor: Color?
    private(set) var placements: [String: Placement] { didSet { save(placements, key: "placements") } }
    var lastDisplay: String {
        get { defaults.string(forKey: "lastDisplay") ?? "" }
        set { defaults.set(newValue, forKey: "lastDisplay") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func load<T: Decodable>(_ key: String, _ fallback: T) -> T {
            guard let data = defaults.data(forKey: key),
                  let value = try? JSONDecoder().decode(T.self, from: data) else { return fallback }
            return value
        }
        options = load("options", Options())
        bindings = load("bindings", BindingKey.standard)
        placements = load("placements", [:])
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    func reset() {
        placements = [:]
        lastDisplay = ""
        options = Options()
        bindings = BindingKey.standard
    }

    func remember(_ placement: Placement, display: String) {
        placements[display] = placement
        lastDisplay = display
    }

    var bubbleSize: CGFloat { options.bubbleSize }
    var hover: Bool { options.hover }
    var showProgress: Bool { options.showProgress }
    var showStatus: Bool { options.showStatus }
    var theme: Theme { options.theme }
    var glass: Bool { options.glass }
    var artworkAccent: Bool { options.artworkAccent }
    var accent: Color {
        if artworkAccent, let coverColor { return coverColor }
        return Color(red: 1, green: 0.20, blue: 0.32)
    }

    // Average in sRGB, then require 3:1 against both the light and dark control surfaces.
    func updateAccent(_ image: NSImage?) {
        coverColor = nil
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = data.assumingMemoryBound(to: UInt8.self)
        guard pixel[3] > 200 else { return }
        let rgb = (0..<3).map { Double(pixel[$0]) / Double(pixel[3]) }
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let luminance = linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        guard (0.15...0.29).contains(luminance) else { return }
        coverColor = Color(red: rgb[0], green: rgb[1], blue: rgb[2])
    }
}
