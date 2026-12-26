import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

// Two traffic peaks form an M. Draw in a common, bottom-left-origin coordinate space.
func renderIcon(_ context: CGContext, pixels: Int) {
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = NSBezierPath(roundedRect: rect, xRadius: 188, yRadius: 188)
    color(0xFFF8EF).setFill()
    tile.fill()
    tile.lineWidth = max(3, 0.6 / scale)
    color(0xEADCCE).setStroke()
    tile.stroke()

    func band(_ start: CGPoint, _ end: CGPoint, _ from: UInt32, _ to: UInt32) {
        context.saveGState()
        context.move(to: start)
        context.addLine(to: end)
        context.setLineWidth(pixels <= 32 ? 132 : 124)
        context.setLineCap(.round)
        context.replacePathWithStrokedPath()
        context.clip()
        NSGradient(starting: color(from), ending: color(to))!.draw(
            from: start, to: end, options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation]
        )
        context.restoreGState()
    }

    let left = CGPoint(x: 372, y: 654)
    let middle = CGPoint(x: 512, y: 376)
    let right = CGPoint(x: 652, y: 654)
    // The rising strokes overlap the darker folds without bevels or drop shadows.
    band(left, middle, 0xCF421E, 0xF86427)
    band(right, CGPoint(x: 792, y: 370), 0xEB7017, 0xFF9229)
    band(CGPoint(x: 232, y: 370), left, 0xF24B25, 0xFF723A)
    band(middle, right, 0xFF8023, 0xFFAF30)
}

for (name, px) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    renderIcon(NSGraphicsContext.current!.cgContext, pixels: px)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Unable to encode \(name)")
    }
    try data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
}
