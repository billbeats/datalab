import CoreGraphics
import Foundation

/// An S-shaped tone arm seen from above, like the one on a classic DJ turntable. Drawn once: the base stays still, the arm turns on it.
/// Everything is measured from the pivot, with the needle straight below it.
struct ToneArm {
    /// From the pivot to the needle.
    let length: Double
    private let base: CGImage, arm: CGImage
    private static let fine = 1.5

    init(length: Double) {
        self.length = length
        base = Self.picture(length, shadow: 0.03) { Self.drawBase($0, length) }
        arm = Self.picture(length, shadow: 0.035) { Self.drawArm($0, length) }
    }

    /// `turn` is in degrees from straight down, positive toward the record on the left.
    func draw(_ c: CGContext, pivot: CGPoint, turn: Double) {
        let box = CGRect(x: -length * 0.5, y: -length * 1.25, width: length, height: length * 1.75)
        c.saveGState()
        c.interpolationQuality = .high
        c.translateBy(x: pivot.x, y: pivot.y)
        c.draw(base, in: box)
        c.rotate(by: -turn * .pi / 180)
        c.draw(arm, in: box)
        c.restoreGState()
    }

    private static func picture(_ l: Double, shadow: Double, _ draw: (CGContext) -> Void) -> CGImage {
        let c = canvas(Int(l * fine), Int(l * 1.75 * fine), clear: true)
        c.scaleBy(x: fine, y: fine)
        c.translateBy(x: l * 0.5, y: l * 1.25)
        c.setShadow(offset: CGSize(width: l * shadow * 0.5, height: -l * shadow), blur: l * shadow * 1.6, color: CGColor(gray: 0, alpha: 0.75))
        // One shadow for the whole part, not one for each stroke.
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        draw(c)
        c.endTransparencyLayer()
        return c.makeImage()!
    }

    private static func gray(_ v: Double, _ alpha: Double = 1) -> CGColor { CGColor(gray: v, alpha: alpha) }
    private static func round(_ x: Double, _ y: Double, _ r: Double) -> CGRect { CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2) }
    /// Fills a shape with metal, light to dark through the given grays.
    private static func metal(_ c: CGContext, _ path: CGPath, _ grays: [Double], from: CGPoint, to: CGPoint) {
        c.saveGState()
        c.addPath(path); c.clip()
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: grays.map { CGColor(srgbRed: $0, green: $0, blue: min(1, $0 * 1.015), alpha: 1) } as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    private static func disc(_ c: CGContext, _ x: Double, _ y: Double, _ r: Double, _ grays: [Double]) {
        metal(c, CGPath(ellipseIn: round(x, y, r), transform: nil), grays, from: CGPoint(x: x - r * 0.7, y: y + r * 0.7), to: CGPoint(x: x + r * 0.7, y: y - r * 0.7))
    }

    private static func drawBase(_ c: CGContext, _ l: Double) {
        // The height ring with its ridges, and the plate inside it.
        let r = l * 0.15
        disc(c, 0, 0, r, [0.62, 0.36, 0.22])
        c.setStrokeColor(gray(0.1, 0.55)); c.setLineWidth(l * 0.004)
        for i in 0..<72 { let a = Double(i) / 72 * 2 * .pi; c.move(to: CGPoint(x: cos(a) * r * 0.9, y: sin(a) * r * 0.9)); c.addLine(to: CGPoint(x: cos(a) * r * 0.99, y: sin(a) * r * 0.99)) }
        c.strokePath()
        disc(c, 0, 0, r * 0.88, [0.8, 0.56, 0.4])
        disc(c, 0, 0, r * 0.8, [0.34, 0.24, 0.17])
        // The anti-skating dial.
        disc(c, l * 0.1, -l * 0.115, l * 0.042, [0.85, 0.55, 0.35])
        disc(c, l * 0.1, -l * 0.115, l * 0.031, [0.2, 0.13, 0.09])
        c.setStrokeColor(gray(0.9)); c.setLineWidth(l * 0.005); c.move(to: CGPoint(x: l * 0.1, y: -l * 0.115)); c.addLine(to: CGPoint(x: l * 0.082, y: -l * 0.097)); c.strokePath()
    }

    private static func drawArm(_ c: CGContext, _ l: Double) {
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * l, y: y * l) }
        func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ corner: Double, _ grays: [Double]) {
            let box = CGRect(x: (x - w / 2) * l, y: y * l, width: w * l, height: h * l)
            metal(c, CGPath(roundedRect: box, cornerWidth: corner * l, cornerHeight: corner * l, transform: nil), grays, from: CGPoint(x: box.minX, y: 0), to: CGPoint(x: box.maxX, y: 0))
        }
        // Behind the pivot: the shaft, the black counterweight and its silver dial.
        bar(0, 0.04, 0.034, 0.27, 0.008, [0.4, 0.9, 0.7, 0.3])
        bar(0, 0.155, 0.122, 0.115, 0.012, [0.05, 0.3, 0.16, 0.1, 0.03])
        bar(0, 0.175, 0.124, 0.006, 0, [0.2, 0.5, 0.3, 0.12])
        bar(0, 0.245, 0.124, 0.006, 0, [0.2, 0.5, 0.3, 0.12])
        bar(0, 0.122, 0.112, 0.032, 0.005, [0.4, 0.96, 0.78, 0.6, 0.34])
        c.setStrokeColor(gray(0.12, 0.8)); c.setLineWidth(l * 0.003)
        for i in -4...4 { let x = sin(Double(i) * 0.33) * 0.054; c.move(to: p(x, 0.126)); c.addLine(to: p(x, i % 2 == 0 ? 0.144 : 0.137)) }
        c.strokePath()

        // The S: a long straight run that leans in, a bow away from the record, then back to the headshell.
        let tube = CGMutablePath()
        tube.move(to: p(0, 0.02))
        tube.addLine(to: p(-0.026, -0.34))
        tube.addCurve(to: p(0.094, -0.665), control1: p(-0.036, -0.49), control2: p(0.088, -0.52))
        tube.addCurve(to: p(0.058, -0.835), control1: p(0.096, -0.74), control2: p(0.078, -0.785))
        c.setLineCap(.butt); c.setLineJoin(.round)
        for (width, shift, tone) in [(0.040, 0.0, 0.16), (0.036, 0, 0.42), (0.027, -0.002, 0.66), (0.018, -0.004, 0.84), (0.007, -0.006, 1)] {
            c.saveGState(); c.translateBy(x: shift * l, y: 0); c.addPath(tube); c.setStrokeColor(gray(tone)); c.setLineWidth(width * l); c.strokePath(); c.restoreGState()
        }

        // The pivot housing with its two bearing screws.
        bar(0, -0.03, 0.2, 0.06, 0.012, [0.32, 0.9, 0.62, 0.86, 0.3])
        disc(c, 0, 0, l * 0.07, [0.95, 0.66, 0.38])
        disc(c, 0, 0, l * 0.056, [0.42, 0.62, 0.84])
        disc(c, 0, 0, l * 0.026, [0.24, 0.14, 0.08])
        for x in [-0.086, 0.086] { disc(c, x * l, 0, l * 0.012, [0.3, 0.2, 0.12]) }

        // The headshell, turned in toward the middle of the record. In here the needle is at (0, 0) and the tube comes from above.
        c.saveGState()
        c.translateBy(x: 0, y: -l); c.rotate(by: -atan2(0.058, 0.165)); c.scaleBy(x: 1.18, y: 1.1)
        bar(0, 0.148, 0.046, 0.034, 0.004, [0.3, 0.95, 0.7, 0.28])
        c.setStrokeColor(gray(0.15, 0.6)); c.setLineWidth(l * 0.003)
        for i in 0..<7 { let x = (Double(i) - 3) * 0.0066; c.move(to: p(x, 0.151)); c.addLine(to: p(x, 0.179)) }
        c.strokePath()
        // The finger lift.
        c.move(to: p(0.03, 0.03)); c.addCurve(to: p(0.104, 0.052), control1: p(0.066, 0.024), control2: p(0.088, 0.03))
        c.setLineCap(.round); c.setStrokeColor(gray(0.25)); c.setLineWidth(l * 0.015); c.strokePath()
        c.move(to: p(0.03, 0.031)); c.addCurve(to: p(0.104, 0.053), control1: p(0.066, 0.025), control2: p(0.088, 0.031))
        c.setStrokeColor(gray(0.86)); c.setLineWidth(l * 0.009); c.strokePath()
        // The cartridge shows at the front.
        bar(0, -0.03, 0.062, 0.07, 0.006, [0.04, 0.2, 0.1, 0.03])
        let shell = CGMutablePath()
        shell.addLines(between: [p(-0.022, 0.15), p(0.022, 0.15), p(0.042, 0.108), p(0.042, -0.006), p(0.034, -0.016), p(-0.034, -0.016), p(-0.042, -0.006), p(-0.042, 0.108)])
        shell.closeSubpath()
        metal(c, shell, [0.5, 0.93, 0.8, 0.68, 0.4], from: p(-0.042, 0), to: p(0.042, 0))
        c.addPath(shell); c.setStrokeColor(gray(0.14, 0.8)); c.setLineWidth(l * 0.004); c.strokePath()
        // Mounting slots with their screws.
        for x in [-0.021, 0.021] {
            c.addPath(CGPath(roundedRect: CGRect(x: (x - 0.0055) * l, y: 0.012 * l, width: 0.011 * l, height: 0.066 * l), cornerWidth: 0.005 * l, cornerHeight: 0.005 * l, transform: nil))
            c.setFillColor(gray(0.1)); c.fillPath()
            disc(c, x * l, 0.042 * l, l * 0.0105, [0.98, 0.7, 0.4])
        }
        c.restoreGState()
    }
}
