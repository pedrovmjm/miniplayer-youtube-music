// Regenerates the app, extension and store icons: swift Assets/icon.swift (from the repository root).
import AppKit

func png(_ size: Int, to path: String) {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let s = CGFloat(size) / 1024
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
        NSRect(x: x * s, y: y * s, width: w * s, height: h * s)
    }
    // Small sizes use the whole canvas so the mark stays legible.
    let inset: CGFloat = size <= 48 ? 16 : 100
    let tile = NSBezierPath(roundedRect: rect(inset, inset, 1024 - 2 * inset, 1024 - 2 * inset),
                            xRadius: 200 * s, yRadius: 200 * s)
    NSGradient(starting: NSColor(red: 0.16, green: 0.14, blue: 0.30, alpha: 1),
               ending: NSColor(red: 0.36, green: 0.27, blue: 0.70, alpha: 1))!.draw(in: tile, angle: 90)
    NSColor.white.setFill()
    // A beamed pair of notes.
    NSBezierPath(ovalIn: rect(270, 270, 210, 170)).fill()
    NSBezierPath(ovalIn: rect(550, 330, 210, 170)).fill()
    NSBezierPath(rect: rect(420, 355, 60, 370)).fill()
    NSBezierPath(rect: rect(700, 415, 60, 370)).fill()
    let beam = NSBezierPath()
    for (i, point) in [(420.0, 650.0), (760.0, 710.0), (760.0, 820.0), (420.0, 760.0)].enumerated() {
        let p = NSPoint(x: point.0 * s, y: point.1 * s)
        if i == 0 { beam.move(to: p) } else { beam.line(to: p) }
    }
    beam.fill()
    NSGraphicsContext.current?.flushGraphics()
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

for size in [16, 32, 48, 128] { png(size, to: "Extension/icon\(size).png") }
png(300, to: "Assets/store-logo.png")
let set = NSTemporaryDirectory() + UUID().uuidString + ".iconset"
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    png(size, to: "\(set)/icon_\(size)x\(size).png")
    png(size * 2, to: "\(set)/icon_\(size)x\(size)@2x.png")
}
let iconutil = try! Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                                arguments: ["-c", "icns", set, "-o", "Assets/AppIcon.icns"])
iconutil.waitUntilExit()
try! FileManager.default.removeItem(atPath: set)
exit(iconutil.terminationStatus)
