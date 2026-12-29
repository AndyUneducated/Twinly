import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Draws the source app's icon with a small coloured badge, so twins are easy to tell apart in the Dock.
public enum BadgeIcon {
    /// The badge text, taken from the last word of the name: its number if it ends in one
    /// ("Claude 2" → "2", "Chrome 12" → "12"), otherwise its first character ("WeChat Work" → "W").
    /// A name that is an email address counts up to the "@", so "claude2@example.com" → "2" and five accounts
    /// of one app don't all get the same letter.
    public static func badgeText(for name: String) -> String {
        guard let last = name.split(separator: " ").last else { return "2" }
        let word = last.split(separator: "@").first ?? last
        let digits = String(word.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        if !digits.isEmpty { return String(digits.suffix(2)) }
        return word.first.map { String($0).uppercased() } ?? "2"
    }

    static let palette: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPink, .systemPurple, .systemTeal, .systemRed]

    /// The twin's palette slot: the one chosen for it, or (older twins) one derived from its ID.
    public static func colorIndex(for twin: Twin) -> Int {
        if let index = twin.badgeColorIndex, palette.indices.contains(index) { return index }
        return Int(twin.id.uuid.0) % palette.count
    }

    public static func badgeColor(for twin: Twin) -> NSColor { palette[colorIndex(for: twin)] }

    /// The palette slot the fewest of these twins use, so a new twin looks different from the others
    /// for as long as there are colours left.
    public static func leastUsedColorIndex(among twins: [Twin]) -> Int {
        var uses = [Int](repeating: 0, count: palette.count)
        for twin in twins { uses[colorIndex(for: twin)] += 1 }
        return uses.indices.min { uses[$0] < uses[$1] } ?? 0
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

    /// Writes a badged `.icns` (256, 512 and 1024 px) for a bundle's `Resources` folder.
    public static func writeICNS(sourceApp: URL, text: String, color: NSColor, to url: URL) throws {
        let images = [256, 512, 1024].compactMap { render(sourceApp: sourceApp, text: text, color: color, pixels: $0) }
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
