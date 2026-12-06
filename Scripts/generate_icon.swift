import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = root.appendingPathComponent(".build/AppIcon.iconset")
let resources = root.appendingPathComponent("Resources")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func drawIcon(size: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0,
    )!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }
    context.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 184, yRadius: 184)
    context.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.2)
    shadow.shadowBlurRadius = 18
    shadow.shadowOffset = NSSize(width: 0, height: -9)
    shadow.set()
    NSColor.systemBlue.setFill()
    tile.fill()
    context.restoreGraphicsState()

    NSGradient(
        starting: NSColor(srgbRed: 0.08, green: 0.57, blue: 0.98, alpha: 1),
        ending: NSColor(srgbRed: 0.06, green: 0.29, blue: 0.86, alpha: 1),
    )!.draw(in: tile, angle: -90)

    let speaker = NSBezierPath(
        roundedRect: NSRect(x: 366, y: 256, width: 292, height: 512),
        xRadius: 38,
        yRadius: 38,
    )
    NSColor.white.setFill()
    speaker.fill()

    let recess = NSColor(srgbRed: 0.08, green: 0.38, blue: 0.88, alpha: 1)
    recess.setFill()
    NSBezierPath(ovalIn: NSRect(x: 478, y: 644, width: 68, height: 68)).fill()
    NSBezierPath(ovalIn: NSRect(x: 416, y: 334, width: 192, height: 192)).fill()
    NSColor.white.withAlphaComponent(0.92).setStroke()
    let cone = NSBezierPath(ovalIn: NSRect(x: 446, y: 364, width: 132, height: 132))
    cone.lineWidth = 10
    cone.stroke()

    return bitmap.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let data = try drawIcon(size: points * scale)
        try data.write(to: iconset.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
        if points == 512, scale == 2 {
            try data.write(to: resources.appendingPathComponent("AppIcon.png"))
        }
    }
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = [
    "--convert",
    "icns",
    "--output",
    resources.appendingPathComponent("AppIcon.icns").path,
    iconset.path,
]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    throw NSError(domain: "IconGeneration", code: Int(process.terminationStatus))
}

print("Generated Resources/AppIcon.png and Resources/AppIcon.icns")
