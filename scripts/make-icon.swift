#!/usr/bin/env swift
// Renders Twinly's app icon (two overlapping windows on an indigo gradient) into the asset catalog.
// Usage: swift scripts/make-icon.swift Twinly/Assets.xcassets/AppIcon.appiconset
import AppKit

let output = URL(filePath: CommandLine.arguments.dropFirst().first ?? "Twinly/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels)

    // macOS icon grid: the rounded square fills ~80% of the canvas.
    let inset = s * 0.1
    let plate = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let platePath = NSBezierPath(roundedRect: plate, xRadius: plate.width * 0.225, yRadius: plate.width * 0.225)
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.25)
    shadow.shadowBlurRadius = s * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.set()
    NSGradient(colors: [
        NSColor(red: 0.36, green: 0.42, blue: 0.98, alpha: 1),
        NSColor(red: 0.55, green: 0.30, blue: 0.93, alpha: 1),
    ])!.draw(in: platePath, angle: -60)
    NSGraphicsContext.current?.restoreGraphicsState()

    // Two windows: the back one translucent, the front one solid white.
    let w = plate.width * 0.46
    let r = w * 0.2
    let back = NSRect(x: plate.minX + plate.width * 0.18, y: plate.minY + plate.height * 0.34, width: w, height: w)
    let front = NSRect(x: plate.minX + plate.width * 0.36, y: plate.minY + plate.height * 0.18, width: w, height: w)

    NSColor.white.withAlphaComponent(0.45).setFill()
    NSBezierPath(roundedRect: back, xRadius: r, yRadius: r).fill()

    NSGraphicsContext.current?.saveGraphicsState()
    let frontShadow = NSShadow()
    frontShadow.shadowColor = .black.withAlphaComponent(0.2)
    frontShadow.shadowBlurRadius = s * 0.03
    frontShadow.set()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: front, xRadius: r, yRadius: r).fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    // Title-bar dots on the front window.
    let dot = w * 0.085
    for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
        color.setFill()
        let x = front.minX + w * 0.13 + CGFloat(i) * dot * 1.6
        NSBezierPath(ovalIn: NSRect(x: x, y: front.maxY - w * 0.2, width: dot, height: dot)).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for point in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = point * scale
        let file = "icon_\(point)x\(point)\(scale == 2 ? "@2x" : "").png"
        try render(pixels).write(to: output.appending(path: file))
        images.append(["idiom": "mac", "size": "\(point)x\(point)", "scale": "\(scale)x", "filename": file])
    }
}
let contents: [String: Any] = ["images": images, "info": ["version": 1, "author": "xcode"]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: output.appending(path: "Contents.json"))
print("Wrote \(images.count) icons to \(output.path)")
