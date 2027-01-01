import AppKit
import CoreImage

public enum TeaserLook: String, CaseIterable, Identifiable, Sendable {
    case cover = "Cover", poster = "Poster", record = "Record"
    public var id: String { rawValue }
}

/// What a teaser says. The message and the site can be empty.
public struct TeaserWords: Sendable, Equatable {
    public var title: String, artist: String, album: String, message: String, site: String
    public init(title: String, artist: String, album: String, message: String, site: String) {
        (self.title, self.artist, self.album, self.message, self.site) = (title, artist, album, message, site)
    }
    /// The site without what nobody reads out.
    var shownSite: String {
        var s = site.trimmingCharacters(in: .whitespacesAndNewlines)
        for start in ["https://", "http://", "www."] where s.lowercased().hasPrefix(start) { s.removeFirst(start.count) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

/// A short clip, tall or square. On a tall one, words stay inside the part the apps leave clear; the bottom only has the wave.
/// Everything is placed for the tall shape. The square one draws the same parts smaller, in their own places.
/// With `from` and `length` it follows only that part of the sound, which is how the preview works.
final class TeaserPicture: MovingPicture, @unchecked Sendable {
    let shape: VideoShape, sound: VideoSound
    private let look: TeaserLook, colors: CoverColors, art: CGImage, from: Double, length: Double
    private let W = 1080.0, H: Double, mid = 540.0, tall: Bool, k: Double
    private var back: CGImage!, cover: CGImage!, disc: CGImage!, fade: CGImage!
    private struct Words { let image: CGImage, w: Double, h: Double, base: Double }
    private var titleW: [Words] = [], artistW: Words!, callSmall: Words?, callBig: [Words] = [], siteW: Words?, siteBig: Words?
    private let titleSize: Double
    private var toneArm: ToneArm!
    /// The Cover look from top to bottom: each line of words with where it stands, and the cover between them.
    private struct Row { let words: Words, y: Double, beats: Bool }
    private var rows: [Row] = [], coverAt = 0.0, coverSize = 0.0

    init(_ look: TeaserLook, shape: VideoShape = .tall, sound: VideoSound, words: TeaserWords, cover: CGImage?, from: Double = 0, length: Double? = nil) {
        self.shape = shape; H = Double(shape.size.height); tall = shape == .tall; k = tall ? 1 : 0.72
        self.look = look; self.sound = sound; self.from = from; self.length = length ?? sound.length
        colors = CoverColors(cover)
        art = Self.square(cover ?? VideoPicture.plain(words.album, colors))
        let title = words.title, artist = words.artist, call = words.message.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), site = words.shownSite
        let room = tall ? 840.0 : 1180
        let one = fit(title, width: room, height: 200, most: 1, font: heavy), f = one.size >= 84 ? one : fit(title, width: room, height: look == .poster ? 150 : 190, most: 2, font: heavy)
        titleSize = min(f.size, look == .poster ? 88 : 112)
        titleW = f.lines.map { drawn($0, titleSize, heavy, colors.text) }
        artistW = drawn(artist, min(44, (room - 40) / line(artist, 100, demi).width * 100), demi, colors.text.copy(alpha: 0.82)!)
        callSmall = call.isEmpty ? nil : pillWords(call, heavy, dark, kern: 3)
        // Over a square poster the message keeps to one line when it can, so it stays off the faces.
        let low = !tall && look == .poster, wide = fit(call, width: room + 10, height: 200, most: 1, font: heavy)
        let b = low && wide.size >= 100 ? wide : fit(call, width: room + 10, height: low ? 260 : 420, most: 2, font: heavy)
        callBig = b.lines.map { drawn($0, min(b.size, low ? 170 : tall || b.lines.count > 1 ? 196 : 250), heavy, look == .poster ? colors.text : colors.accent) }
        siteW = site.isEmpty ? nil : pillWords(site, bold, colors.text)
        siteBig = site.isEmpty ? nil : drawn(site, min(60, room / line(site, 100, bold).width * 100), bold, colors.text)
        back = blur(540, shape.size.height / 2, 0.05)
        // Only what this look uses is drawn.
        switch look {
        case .record: disc = record(); toneArm = ToneArm(length: 343 * (tall ? 1.34 : 1.26) * 1.03)
        case .cover:
            stack(title: title, artist: artist, call: call, site: site)
            let k = canvas(900, 900, clear: true); k.interpolationQuality = .high
            k.setShadow(offset: CGSize(width: 0, height: -10), blur: 46, color: CGColor(gray: 0, alpha: 0.7)); k.draw(art, in: CGRect(x: 50, y: 50, width: 800, height: 800)); self.cover = k.makeImage()
        case .poster:
            let g = canvas(1080, 1080, clear: true); g.interpolationQuality = .high; g.draw(art, in: CGRect(x: 0, y: 0, width: 1080, height: 1080))
            g.setBlendMode(.destinationIn)
            let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0, 1])!
            g.drawLinearGradient(grad, start: CGPoint(x: 0, y: tall ? 40 : 110), end: CGPoint(x: 0, y: tall ? 420 : 470), options: [.drawsAfterEndLocation, .drawsBeforeStartLocation]); fade = g.makeImage()
        }
    }
    private var dark: CGColor { CGColor(srgbRed: 0.05, green: 0.045, blue: 0.05, alpha: 1) }
    private func drawn(_ s: String, _ size: Double, _ font: String, _ color: CGColor, kern: Double = 0, shadow: Bool = true) -> Words {
        let l = line(s, size, font, color, kern: kern), w = l.width - kern, pad = 30.0, c = canvas(Int(w + pad * 2) + 2, Int(size * 1.4 + pad * 2), clear: true)
        if shadow { c.setShadow(offset: CGSize(width: 0, height: -3), blur: 18, color: CGColor(gray: 0, alpha: 0.7)) }
        c.textPosition = CGPoint(x: pad, y: pad + size * 0.3); CTLineDraw(l.line, c)
        return Words(image: c.makeImage()!, w: Double(c.width), h: Double(c.height), base: pad + size * 0.3)
    }
    /// Centered on `mid`, with the letters standing on `y`.
    private func put(_ c: CGContext, _ w: Words, _ y: Double, _ scale: Double = 1, _ alpha: Double = 1) {
        c.saveGState(); c.setAlpha(alpha); c.translateBy(x: mid, y: y); c.scaleBy(x: scale, y: scale)
        c.draw(w.image, in: CGRect(x: -w.w / 2, y: -w.base, width: w.w, height: w.h)); c.restoreGState()
    }
    /// Words for a pill, made smaller when they are long.
    private func pillWords(_ s: String, _ font: String, _ color: CGColor, kern: Double = 0) -> Words {
        drawn(s, min(45, 740 / line(s, 100, font, kern: kern * 2).width * 100), font, color, kern: kern, shadow: false)
    }
    /// The middle of a cover that isn't square.
    private static func square(_ art: CGImage) -> CGImage {
        let side = min(art.width, art.height)
        return art.width == art.height ? art : art.cropping(to: CGRect(x: (art.width - side) / 2, y: (art.height - side) / 2, width: side, height: side)) ?? art
    }
    /// Artist, cover, song, message and site, with even gaps. The cover gets the room the words leave.
    private func stack(title: String, artist: String, call: String, site: String) {
        let wide = tall ? 860.0 : 980
        typealias Block = (lines: [Words], size: Double, height: Double, beats: Bool)
        func block(_ s: String, _ font: String, _ color: CGColor, height: Double, size most: Double, lines: Int, beats: Bool = false) -> Block? {
            let f = fit(s, width: wide, height: height, most: lines, font: font), size = min(f.size, most)
            guard !f.lines.isEmpty else { return nil }
            // Capitals reach 0.72 of the size up. Small letters such as g hang below.
            return (f.lines.map { drawn($0, size, font, color) }, size, size * (0.72 + 0.98 * Double(f.lines.count - 1) + (beats ? 0 : 0.14)), beats)
        }
        let over = block(artist, heavy, colors.text, height: tall ? 220 : 110, size: tall ? 130 : 100, lines: tall ? 2 : 1)
        let under = [block(title, heavy, colors.text, height: tall ? 130 : 66, size: tall ? 92 : 64, lines: tall ? 2 : 1),
                     block(call, heavy, colors.accent, height: tall ? 220 : 150, size: tall ? 200 : 150, lines: 2, beats: true),
                     block(site, bold, colors.text, height: 90, size: tall ? 56 : 42, lines: 1)].compactMap { $0 }
        let top = tall ? 1730.0 : 1046, bottom = tall ? 490.0 : 112, all = [over].compactMap { $0 } + under, least = tall ? 36.0 : 26
        let room = top - bottom - all.map(\.height).reduce(0, +)
        coverSize = min(tall ? 720 : 620, room - least * Double(all.count))
        let gap = min(least * 1.8, (room - coverSize) / Double(max(1, all.count)))
        // Whatever is still left goes above and below.
        var y = top - (room - coverSize - gap * Double(all.count)) / 2
        func place(_ b: Block) {
            for (i, w) in b.lines.enumerated() { rows.append(Row(words: w, y: y - b.size * (0.72 + 0.98 * Double(i)), beats: b.beats)) }
            y -= b.height + gap
        }
        if let over { place(over) }
        coverAt = y - coverSize / 2
        y -= coverSize + gap
        under.forEach(place)
    }
    private func blur(_ w: Int, _ h: Int, _ much: Double) -> CGImage {
        let c = canvas(w, h); c.interpolationQuality = .high; let s = Double(h)
        c.draw(art, in: CGRect(x: (Double(w) - s) / 2, y: 0, width: s, height: s))
        let i = CIImage(cgImage: c.makeImage()!)
        return CIContext().createCGImage(i.clampedToExtent().applyingGaussianBlur(sigma: Double(w) * much).cropped(to: i.extent), from: i.extent)!
    }
    private func record() -> CGImage {
        let n = 880.0, c = canvas(Int(n), Int(n), clear: true), o = CGPoint(x: n / 2, y: n / 2)
        func ring(_ r: Double) -> CGRect { CGRect(x: o.x - r, y: o.y - r, width: r * 2, height: r * 2) }
        c.setFillColor(CGColor(gray: 0.055, alpha: 1)); c.fillEllipse(in: ring(430))
        for (i, r) in stride(from: 262.0, to: 424, by: 3.2).enumerated() { c.setStrokeColor(CGColor(gray: i % 13 == 12 ? 0.02 : 0.11 + 0.05 * Double(i % 3), alpha: 1)); c.setLineWidth(i % 13 == 12 ? 4 : 1); c.strokeEllipse(in: ring(r)) }
        c.saveGState(); c.addEllipse(in: ring(250)); c.clip(); c.interpolationQuality = .high; c.draw(art, in: ring(250)); c.restoreGState()
        c.setStrokeColor(CGColor(gray: 0.02, alpha: 1)); c.setLineWidth(5); c.strokeEllipse(in: ring(250))
        c.setFillColor(CGColor(gray: 0.03, alpha: 1)); c.fillEllipse(in: ring(13))
        return c.makeImage()!
    }

    func draw(_ frame: Int, in c: CGContext) {
        draw(Double(frame) / Double(VideoSound.fps), in: c)
    }
    /// Any moment, `t` seconds in.
    func draw(_ t: Double, in c: CGContext) {
        let heard = from + t, b = sound.bass(heard), all = CGRect(x: 0, y: 0, width: W, height: H), levels = sound.levels(Int((heard * Double(VideoSound.fps)).rounded())), r = sound.rattle(heard)
        // The last three seconds: the words leave and the message takes over.
        let end = length > 7 && !(callBig.isEmpty && siteBig == nil) ? length - 3.2 : .infinity, out = smooth((t - end) / 0.45), big = look != .record ? 0 : t < end + 0.2 ? 0 : 1 - landing((t - end - 0.2) / 0.55)
        let pop = 1 + (look == .cover ? 0.05 : 0.14) * pow(1 - min(1, t / 0.5), 3)
        c.interpolationQuality = .low
        let z = 1.05 + 0.10 * b
        c.draw(back, in: CGRect(x: W * (1 - z) / 2, y: H * (1 - z) / 2, width: W * z, height: H * z))
        c.setFillColor(CGColor(srgbRed: 0.05, green: 0.04, blue: 0.045, alpha: min(0.86, colors.dim + 0.06) - 0.22 * b)); c.fill(all)
        // The wave along the bottom, behind the apps' own buttons and caption.
        func bottomWave() { if tall { wave(c, levels, 230, look == .record ? 110 : 170) } else { wave(c, levels, look == .poster ? 0 : 52, look == .poster ? 30 : 40) } }
        if look != .record { bottomWave() }
        /// Moves what is drawn around `y` on the tall shape to its place on the square one.
        func placed(_ y: Double, _ square: Double, _ draw: () -> Void) {
            guard !tall else { return draw() }
            c.saveGState(); c.translateBy(x: mid, y: square); c.scaleBy(x: k, y: k); c.translateBy(x: -mid, y: -y); draw(); c.restoreGState()
        }

        switch look {
        case .cover:
            let o = CGPoint(x: W / 2 + r.x * 4, y: coverAt + r.y * 4), size = coverSize * 900 / 800, grow = pop * (1 + 0.02 * b)
            glow(c, o, coverSize * 0.9 + 120 * b, 0.55 * b)
            c.saveGState(); c.interpolationQuality = .high; c.translateBy(x: o.x, y: o.y); c.rotate(by: r.turn * 0.35 * .pi / 180); c.scaleBy(x: grow, y: grow)
            c.draw(cover, in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size)); c.restoreGState()
            let arrive = landing(t / 0.5)
            for row in rows { put(c, row.words, row.y, row.beats ? (1 + 0.025 * b) * (1 + 0.08 * arrive) : 1) }
        case .record:
            // Large, with the words over its lower half.
            let at = tall ? 1200.0 : 575, grow = tall ? 1.34 : 1.26
            c.saveGState(); c.translateBy(x: mid, y: at); c.scaleBy(x: grow, y: grow); c.translateBy(x: -mid, y: -1400)
            do {
                let o = CGPoint(x: W / 2, y: 1400)
                glow(c, o, 640 + 120 * b, 0.6 * b)
                around(c, o, 362, levels)
                c.saveGState(); c.interpolationQuality = .high; c.translateBy(x: o.x + r.x * 2, y: o.y + r.y * 2); c.rotate(by: -t * 2 * .pi * 33.333 / 60 * 0.5); c.scaleBy(x: pop * 0.4, y: pop * 0.4)
                c.scaleBy(x: 2, y: 2); c.draw(disc, in: CGRect(x: -440, y: -440, width: 880, height: 880)); c.restoreGState()
                // Light stays still while the record turns.
                c.saveGState(); c.addEllipse(in: CGRect(x: o.x - 343, y: o.y - 343, width: 686, height: 686)); c.addEllipse(in: CGRect(x: o.x - 202, y: o.y - 202, width: 404, height: 404)); c.clip(using: .evenOdd)
                for a in [0.9, 0.9 + .pi] { for (w, k) in [(0.34, 0.035), (0.2, 0.05), (0.09, 0.06)] { c.setFillColor(CGColor(gray: 1, alpha: k)); c.move(to: o); c.addArc(center: o, radius: 380, startAngle: a - w, endAngle: a + w, clockwise: false); c.fillPath() } }
                c.restoreGState()
            }
            c.restoreGState()
            // The arm sits on the right and creeps inward as the record plays. A bass hit nudges it.
            let radius = 343 * grow
            toneArm.draw(c, pivot: CGPoint(x: mid + radius * 0.98, y: at + radius * 0.84), turn: 9 + 3 * min(1, t / length) + r.turn * 0.12)
            shade(c, from: tall ? 1120 : 560, to: tall ? 820 : 300)
            bottomWave()
            placed(975, tall ? 975 : 440) { lower(c, t, b, out, big, 975) }
        case .poster:
            let s = pop * (1.02 + 0.03 * b), side = W * s
            c.saveGState(); c.interpolationQuality = .medium; c.draw(fade, in: CGRect(x: (W - side) / 2 + r.x * 4, y: H - side + (side - W) / 2 + r.y * 4, width: side, height: side)); c.restoreGState()
            placed(1010, 345 + Double(max(0, titleW.count - 1)) * 62 + (callBig.count > 1 ? 50 : 0) - (callBig.isEmpty ? 70 : 0)) {
                var y = callBig.isEmpty ? 900.0 : 1010
                let beat = 1 + 0.025 * b, arrive = landing(t / 0.5), size = callBig.count > 1 ? 0.86 : 1.0
                for w in callBig { put(c, w, y - (w.h - 60) / 1.4 * 0.62 * size, beat * size * (1 + 0.1 * arrive)); y -= (w.h - 60) / 1.4 * 0.86 * size }
                y -= 92
                for w in titleW { put(c, w, y); y -= titleSize }
                put(c, artistW, y + titleSize - 68)
                if let siteW { pill(c, siteW, y + titleSize - 176, 1, outline: true) }
            }
        }
    }
    /// Title, artist, message and site under the picture. At the end the message takes over, and the site stays.
    private func lower(_ c: CGContext, _ t: Double, _ b: Double, _ out: Double, _ big: Double, _ top: Double) {
        // Where the site rests, under everything else, and where it goes when the big message comes in.
        let titleEnd = top - titleSize * 0.74 - (titleW.count == 1 ? 12 : 0) - Double(max(0, titleW.count - 1)) * titleSize * 0.98
        let rest = titleEnd - (callSmall == nil ? 184 : 280)
        let size = callBig.first.map { ($0.h - 60) / 1.4 } ?? 120, first = top - 30 - size * 0.72
        let last = callBig.isEmpty ? first - 40 : first - Double(callBig.count - 1) * size * 0.92 - 108
        if out < 1 {
            c.saveGState(); c.translateBy(x: out * out * W * 1.1 / k, y: 0); c.rotate(by: out * 5 * .pi / 180)
            var y = top - titleSize * 0.74 - (titleW.count == 1 ? 12 : 0)
            for w in titleW { put(c, w, y); y -= titleSize * 0.98 }
            y += titleSize * 0.98
            put(c, artistW, y - 72)
            if let callSmall { pill(c, callSmall, y - 184, (1 + 0.03 * b) * (1 - min(0.3, landing((t - 0.15) / 0.5))), outline: false) }
            c.restoreGState()
        }
        if big > 0 {
            c.saveGState(); c.translateBy(x: -(1 - big) * W / k, y: 0)
            var y = first
            for w in callBig { put(c, w, y, 1 + 0.03 * b); y -= size * 0.92 }
            c.restoreGState()
        }
        // The site never leaves the screen: it glides to its place under the big message and grows.
        if let siteBig { put(c, siteBig, rest + (last - rest) * out, 0.76 + ((callBig.isEmpty ? 1.2 : 1) - 0.76) * out) }
    }
    private func pill(_ c: CGContext, _ w: Words, _ y: Double, _ s: Double, outline: Bool) {
        let size = (w.h - 60) / 1.4, box = CGRect(x: -(w.w - 60) / 2 - 34, y: -size * 0.44, width: w.w - 60 + 68, height: size * 1.6)
        c.saveGState(); c.translateBy(x: mid, y: y); c.scaleBy(x: s, y: s); c.addPath(CGPath(roundedRect: box, cornerWidth: 16, cornerHeight: 16, transform: nil))
        if outline { c.setStrokeColor(colors.accent); c.setLineWidth(5); c.strokePath() } else { c.setFillColor(colors.accent); c.fillPath() }
        c.restoreGState(); put(c, w, y, s)
    }
    /// Darkens everything below, so words read over a picture.
    private func shade(_ c: CGContext, from: Double, to: Double) {
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [CGColor(gray: 0.03, alpha: 0), CGColor(gray: 0.03, alpha: 0.78)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: from), end: CGPoint(x: 0, y: to), options: .drawsAfterEndLocation)
    }
    private func wave(_ c: CGContext, _ l: [Double], _ y: Double, _ half: Double) {
        let m = l.count * 2, step = W / Double(m), w = step * 0.6
        c.setFillColor(colors.text.copy(alpha: 0.5)!)
        for i in 0..<m { let h = max(0.03, l[i < m / 2 ? m / 2 - 1 - i : i - m / 2]) * half; c.addPath(CGPath(roundedRect: CGRect(x: Double(i) * step + (step - w) / 2, y: y - h, width: w, height: h * 2), cornerWidth: min(w / 2, h), cornerHeight: min(w / 2, h), transform: nil)) }
        c.fillPath()
    }
    private func around(_ c: CGContext, _ o: CGPoint, _ r: Double, _ l: [Double]) {
        c.setStrokeColor(colors.accent); c.setLineWidth(9); c.setLineCap(.round)
        for i in 0..<(l.count * 2) { let v = l[i < l.count ? i : l.count * 2 - 1 - i], a = -.pi / 2 + (Double(i) + 0.5) / Double(l.count * 2) * 2 * .pi, e = r + 6 + 74 * v
            c.move(to: CGPoint(x: o.x + cos(a) * r, y: o.y + sin(a) * r)); c.addLine(to: CGPoint(x: o.x + cos(a) * e, y: o.y + sin(a) * e)) }
        c.strokePath()
    }
    private func glow(_ c: CGContext, _ at: CGPoint, _ radius: Double, _ alpha: Double) {
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [colors.accent.copy(alpha: alpha)!, colors.accent.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        c.drawRadialGradient(g, startCenter: at, startRadius: 0, endCenter: at, endRadius: radius, options: [])
    }
}
