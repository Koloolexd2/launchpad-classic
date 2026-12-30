import AppKit
// Draws an original icon: a 3x3 grid of coloured tiles. Usage: makeicon <out.iconset>
let out = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let colors: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal, .systemBlue, .systemIndigo, .systemPurple, .systemPink]
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale, s = CGFloat(px)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let body = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
        NSGradient(starting: NSColor(white: 0.97, alpha: 1), ending: NSColor(white: 0.8, alpha: 1))!
            .draw(in: NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18), angle: -90)
        let tile = s * 0.16, gap = s * 0.05, start = s * 0.5 - tile * 1.5 - gap
        for i in 0..<9 {
            colors[i].setFill()
            NSBezierPath(roundedRect: NSRect(x: start + CGFloat(i % 3) * (tile + gap), y: start + CGFloat(2 - i / 3) * (tile + gap),
                                             width: tile, height: tile), xRadius: tile * 0.25, yRadius: tile * 0.25).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        try! rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"))
    }
}
