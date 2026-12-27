import AppKit

/// Draws the app icon at every size macOS asks for and packs the result into
/// Resources/AppIcon.icns. Run from the project root:
///
///     swiftc Tools/make-icon.swift -o build/make-icon && ./build/make-icon
///
/// The icon is the menu bar's gauge on a rounded tile, so Spotlight, Finder and
/// the Applications folder show the same thing the menu bar does.

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let output = root.appendingPathComponent("Resources/AppIcon.icns")
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("ai-usage-\(ProcessInfo.processInfo.processIdentifier).iconset")

// MARK: - Drawing

/// One icon at `pixels` x `pixels`, as PNG data.
func render(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    // The macOS icon grid: on a 1024-point canvas the tile is 824 points,
    // centred, with a corner radius of 185.4. Everything scales from that.
    let tile = CGRect(x: size * 100 / 1024, y: size * 100 / 1024,
                      width: size * 824 / 1024, height: size * 824 / 1024)
    let radius = tile.width * 185.4 / 824
    let shape = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)

    // Soft drop shadow, so the tile sits above whatever is behind it.
    NSGraphicsContext.current?.saveGraphicsState()
    NSGraphicsContext.current?.cgContext.setShadow(
        offset: CGSize(width: 0, height: -size * 10 / 1024),
        blur: size * 24 / 1024,
        color: NSColor.black.withAlphaComponent(0.3).cgColor
    )
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    // The tile itself.
    NSGraphicsContext.current?.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [
        NSColor(red: 0.30, green: 0.45, blue: 1.00, alpha: 1),
        NSColor(red: 0.55, green: 0.27, blue: 0.98, alpha: 1),
    ])!.draw(in: tile, angle: -70)
    // A little light from the top edge.
    NSGradient(colorsAndLocations:
        (NSColor.white.withAlphaComponent(0.22), 0),
        (NSColor.white.withAlphaComponent(0), 0.42)
    )!.draw(in: tile, angle: 90)
    NSGraphicsContext.current?.restoreGraphicsState()

    // A hairline around the tile keeps the edge crisp on light backgrounds.
    shape.lineWidth = max(1, size / 512)
    NSColor.white.withAlphaComponent(0.18).setStroke()
    shape.stroke()

    // The gauge, the same symbol family the menu bar shows.
    let gauge = tinted("gauge.with.dots.needle.67percent", pointSize: size * 0.46)
    let glyph = CGRect(
        x: tile.midX - gauge.size.width / 2,
        y: tile.midY - gauge.size.height / 2,
        width: gauge.size.width, height: gauge.size.height
    )
    gauge.draw(in: glyph)

    return rep.representation(using: .png, properties: [:])!
}

/// An SF Symbol filled with a solid colour, on a transparent background.
func tinted(_ name: String, pointSize: CGFloat) -> NSImage {
    let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)!
        .withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium))!
    symbol.isTemplate = true
    return NSImage(size: symbol.size, flipped: false) { rect in
        symbol.draw(in: rect)
        NSColor.white.set()
        rect.fill(using: .sourceAtop)
        return true
    }
}

// MARK: - Packing

try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for variant in variants {
    try render(pixels: variant.pixels)
        .write(to: iconset.appendingPathComponent("\(variant.name).png"))
}

let pack = Process()
pack.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
pack.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try pack.run()
pack.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard pack.terminationStatus == 0 else {
    FileHandle.standardError.write(Data("iconutil failed with status \(pack.terminationStatus)\n".utf8))
    exit(1)
}
print("Wrote \(output.path) (\((try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) bytes)")
