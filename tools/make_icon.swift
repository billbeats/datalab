// Draws tools/DataLab.icns to match StemLab's icon. Run: swift tools/make_icon.swift [A|B|C|D]
import AppKit
func color(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
func pill(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ a: CGFloat = 0.84) {
    NSColor(white: 1, alpha: a).setFill(); let r = min(w, h) / 2
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
}
// Mark area: x 318...706, y 256...376, the same as StemLab's bars.
let marks: [(String, Int, Int, () -> Void)] = [
    ("A", 0x35c08a, 0x14805a, { pill(318, 344, 270, 30); pill(404, 299, 302, 30, 1); pill(318, 254, 220, 30) }),
    ("B", 0x35c08a, 0x14805a, {
        var x = 318.0; for w in [84.0, 132, 60, 82] { pill(x, 288, w, 56); x += w + 10 }
        pill(506, 246, 14, 140, 1) }),
    ("C", 0x9a7bf2, 0x5f3fc4, {
        for (i, (h, on)) in [(74.0, false), (92, false), (66, false), (124, true), (84, false), (72, false)].enumerated() { pill(318 + Double(i) * 67, 252, 50, 0 + h, on ? 1 : 0.7) } }),
    ("D", 0xf5a83a, 0xd9760f, {
        for i in 0..<3 {
            let x = 318 + Double(i) * 139
            NSColor(white: 1, alpha: 0.92).setFill(); NSBezierPath(ovalIn: NSRect(x: x, y: 262, width: 110, height: 110)).fill()
            let t = NSAttributedString(string: "\(i + 1)", attributes: [.font: NSFont(name: "HelveticaNeue-CondensedBlack", size: 84)!, .foregroundColor: color(0xd9760f)])
            let b = t.boundingRect(with: .zero, options: [.usesDeviceMetrics]); t.draw(at: NSPoint(x: x + 55 - b.midX, y: 317 - b.midY + NSFont(name: "HelveticaNeue-CondensedBlack", size: 84)!.descender))
        } }),
]
func render(_ px: Int, _ body: () -> Void, _ w: Int? = nil) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w ?? px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); NSGraphicsContext.current!.imageInterpolation = .high
    body(); return rep.representation(using: .png, properties: [:])!
}
func icon(_ top: Int, _ bottom: Int, _ mark: () -> Void) {
    let shape = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = NSColor(white: 0, alpha: 0.35); shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width: 0, height: -10); shadow.set()
    color(bottom).setFill(); shape.fill(); NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(top), ending: color(bottom))!.draw(in: shape, angle: -90)
    // The word, sized to StemLab's: 676 wide on a 182 high capital, drawn as an outline.
    let f = NSFont(name: "Arial-Black", size: 250)!
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "DATA", attributes: [.font: f, .kern: -6, .foregroundColor: NSColor.white]))
    let c = NSGraphicsContext.current!.cgContext
    c.saveGState(); let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    c.translateBy(x: 512 - 338, y: 446); c.scaleBy(x: 676 / b.width, y: 182 / b.height); c.translateBy(x: -b.minX, y: -b.minY); c.textPosition = .zero
    CTLineDraw(line, c); c.restoreGState(); mark()
}
let pick = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "A"
let (_, top, bottom, mark) = marks.first { $0.0 == pick }!
let set = FileManager.default.temporaryDirectory.appendingPathComponent("DataLab.iconset")
try? FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for (px, end) in [(size, ""), (size * 2, "@2x")] {
        let data = render(px, {
            let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
            icon(top, bottom, mark)
        })
        try! data.write(to: set.appendingPathComponent("icon_\(size)x\(size)\(end).png"))
    }
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "tools/DataLab.icns"]; try! p.run(); p.waitUntilExit()
