// Dessine l'icône de l'application (nuage bleu OneDrive + flèches de synchronisation)
// dans un dossier .iconset, à convertir ensuite avec iconutil.
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

let blue = NSColor(srgbRed: 0.0, green: 0.47, blue: 0.83, alpha: 1)
let sky = NSColor(srgbRed: 0.31, green: 0.65, blue: 0.95, alpha: 1)

func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // fond : carré arrondi clair, légèrement bleuté
    let tile = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shape = NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(srgbRed: 0.98, green: 0.99, blue: 1, alpha: 1),
               ending: NSColor(srgbRed: 0.84, green: 0.92, blue: 0.99, alpha: 1))!.draw(in: shape, angle: -90)

    // nuage en dégradé bleu
    if let cloud = symbol("cloud.fill", size: s * 0.50, weight: .regular, color: .black) {
        let r = NSRect(x: (s - cloud.size.width) / 2, y: (s - cloud.size.height) / 2, width: cloud.size.width, height: cloud.size.height)
        let tinted = NSImage(size: cloud.size, flipped: false) { b in
            NSGradient(starting: sky, ending: blue)!.draw(in: b, angle: -90)
            cloud.draw(in: b, from: .zero, operation: .destinationIn, fraction: 1)
            return true
        }
        tinted.draw(in: r)
    }
    // flèches blanches
    if let arrows = symbol("arrow.triangle.2.circlepath", size: s * 0.17, weight: .bold, color: .white) {
        let r = NSRect(x: (s - arrows.size.width) / 2, y: (s - arrows.size.height) / 2 - s * 0.03,
                       width: arrows.size.width, height: arrows.size.height)
        arrows.draw(in: r)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
