import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Draws the source app's icon with a small coloured badge, so twins are easy to tell apart in the Dock.
public enum BadgeIcon {
    /// The badge text: the last word's first character ("Claude 2" → "2", "WeChat Work" → "W").
    public static func badgeText(for name: String) -> String {
        let last = name.split(separator: " ").last.map(String.init) ?? name
        return last.first.map { String($0).uppercased() } ?? "2"
    }

    /// A stable colour per twin, picked from a small palette.
    public static func badgeColor(for id: UUID) -> NSColor {
        let palette: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPink, .systemPurple, .systemTeal, .systemRed]
        return palette[Int(id.uuid.0) % palette.count]
    }

    /// Renders the badged icon into a bitmap of `pixels` × `pixels`. Works without a window server session.
    public static func render(sourceApp: URL, text: String, color: NSColor, pixels: Int) -> CGImage? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        let size = CGFloat(pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }

        NSWorkspace.shared.icon(forFile: sourceApp.path)
            .draw(in: NSRect(x: 0, y: 0, width: size, height: size))

        // Keep the badge inside the icon's rounded square (the inner ~80% of the canvas). Art that spills
        // outside it makes macOS 26+ shrink the whole icon onto a grey plate.
        let diameter = size * 0.36
        let badge = NSRect(x: size * 0.88 - diameter, y: size * 0.12, width: diameter, height: diameter)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: badge).fill()
        color.setFill()
        NSBezierPath(ovalIn: badge.insetBy(dx: diameter * 0.07, dy: diameter * 0.07)).fill()

        let font = NSFont.systemFont(ofSize: diameter * 0.52, weight: .bold)
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let textSize = string.size()
        string.draw(at: NSPoint(x: badge.midX - textSize.width / 2, y: badge.midY - textSize.height / 2))
        context.flushGraphics()
        return rep.cgImage
    }

    /// Writes a badged `.icns` (256 and 512 px) for a bundle's `Resources` folder.
    public static func writeICNS(sourceApp: URL, text: String, color: NSColor, to url: URL) throws {
        let images = [256, 512].compactMap { render(sourceApp: sourceApp, text: text, color: color, pixels: $0) }
        guard !images.isEmpty,
              let destination = CGImageDestinationCreateWithURL(
                  url as CFURL, UTType.icns.identifier as CFString, images.count, nil)
        else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
        images.forEach { CGImageDestinationAddImage(destination, $0, nil) }
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
    }
}
