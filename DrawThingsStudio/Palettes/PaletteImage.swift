import AppKit

/// A palette drawn as an image of colour blocks: what Send to puts on Generate's
/// moodboard or canvas, so Draw Things sees the colours as a picture.
enum PaletteImage {
    /// Equal bands, side by side across the long edge.
    static func render(_ palette: Palette, width: Int, height: Int) -> NSImage? {
        let colors = palette.colors
        guard !colors.isEmpty, width > 0, height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let cg = ctx.cgContext
        let horizontal = width >= height
        let long = horizontal ? width : height
        for (i, c) in colors.enumerated() {
            // Integer edges, so bands meet with no seam and the last one reaches the edge.
            let a = long * i / colors.count, b = long * (i + 1) / colors.count
            cg.setFillColor(CGColor(srgbRed: c.r / 255, green: c.g / 255, blue: c.b / 255, alpha: 1))
            let rect = horizontal
                ? CGRect(x: a, y: 0, width: b - a, height: height)
                : CGRect(x: 0, y: height - b, width: width, height: b - a)
            cg.fill(rect)
        }
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        return image
    }
}
