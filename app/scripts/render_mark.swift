// Run with swift app/scripts/render_mark.swift from the repository root.
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let resources = root.appendingPathComponent("Resources")
let mark = try String(contentsOf: resources.appendingPathComponent("FlightMark.svg"), encoding: .utf8)

func render(size: Int, tile: Bool, to file: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size)
    let canvas = NSRect(x: 0, y: 0, width: s, height: s)
    var art = canvas
    if tile {
        let face = canvas.insetBy(dx: s * 0.09, dy: s * 0.09)
        let outline = NSBezierPath(roundedRect: face, xRadius: s * 0.185, yRadius: s * 0.185)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = s * 0.035
        shadow.shadowOffset = NSSize(width: 0, height: -s * 0.022)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.set()
        NSColor.white.setFill()
        outline.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor(srgbRed: 0.82, green: 0.89, blue: 1, alpha: 1),
                   ending: .white)!.draw(in: outline, angle: 80)
        art = canvas.insetBy(dx: s * 0.164, dy: s * 0.164).offsetBy(dx: -s * 0.014, dy: -s * 0.01)
    }
    let svg = mark.replacingOccurrences(of: "1024", with: String(size))
    NSImage(data: Data(svg.utf8))!.draw(in: art)
    try rep.representation(using: .png, properties: [:])!.write(to: file)
}

try render(size: 256, tile: false, to: resources.appendingPathComponent("BrandMark.png"))
let icons = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: icons) }
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(size: points * scale, tile: true, to: icons.appendingPathComponent(name))
    }
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", icons.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
