import AppKit
import CoreImage

public enum VideoShape: String, CaseIterable, Identifiable, Sendable {
    case wide = "Wide", square = "Square", tall = "Tall"
    public var id: String { rawValue }
    public var size: (width: Int, height: Int) { self == .wide ? (1920, 1080) : self == .square ? (1080, 1080) : (1080, 1920) }
}

/// Colors taken from the cover, so the words and glow match it.
struct CoverColors {
    var text = CGColor(srgbRed: 0.93, green: 0.92, blue: 0.90, alpha: 1), accent = CGColor(srgbRed: 0.93, green: 0.92, blue: 0.90, alpha: 1)
    /// How much the blurred cover is darkened behind the words: more for a bright cover.
    var dim = 0.66

    init(_ cover: CGImage?) {
        guard let cover else { return }
        let n = 200, c = canvas(n, n)
        c.interpolationQuality = .medium
        c.draw(cover, in: CGRect(x: 0, y: 0, width: n, height: n))
        let p = c.data!.assumingMemoryBound(to: UInt8.self)
        var lights: [(l: Double, r: Double, g: Double, b: Double)] = [], hues = [(w: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 24)
        for i in 0..<n * n {
            let b = Double(p[i * 4]) / 255, g = Double(p[i * 4 + 1]) / 255, r = Double(p[i * 4 + 2]) / 255
            lights.append((0.2126 * r + 0.7152 * g + 0.0722 * b, r, g, b))
            let top = max(r, g, b), low = min(r, g, b), s = top > 0 ? (top - low) / top : 0
            guard s > 0.4, top > 0.3 else { continue }
            let d = top - low, h = top == r ? (g - b) / d : top == g ? 2 + (b - r) / d : 4 + (r - g) / d
            let bin = Int((h < 0 ? h + 6 : h) * 4) % 24, w = s * s * top
            hues[bin] = (hues[bin].w + w, hues[bin].r + r * w, hues[bin].g + g * w, hues[bin].b + b * w)
        }
        let mean = lights.map(\.l).reduce(0, +) / Double(lights.count)
        dim = 0.66 + 0.18 * max(0, min(1, (mean - 0.35) / 0.45))
        // Words: the cover's own light tone, kept close to white so it always reads.
        let bright = lights.sorted { $0.l > $1.l }.prefix(n * n / 10), k = Double(bright.count)
        var t = [bright.map(\.r).reduce(0, +) / k, bright.map(\.g).reduce(0, +) / k, bright.map(\.b).reduce(0, +) / k]
        let peak = max(t.max()!, 0.01)
        t = t.map { max($0 / peak, 0.86) * 0.95 }
        text = CGColor(srgbRed: t[0], green: t[1], blue: t[2], alpha: 1)
        accent = text
        // Accent: the strongest color, if the cover has one.
        func around(_ i: Int) -> (w: Double, r: Double, g: Double, b: Double) {
            [-1, 0, 1].map { hues[(i + $0 + 24) % 24] }.reduce((0, 0, 0, 0)) { ($0.0 + $1.w, $0.1 + $1.r, $0.2 + $1.g, $0.3 + $1.b) }
        }
        let best = hues.indices.map(around).max { $0.w < $1.w }!
        if best.w > 0.002 * Double(n * n) {
            let v = [best.r, best.g, best.b].map { $0 / best.w }, top = v.max()!, lift = max(top, 0.82) / top
            var a = v.map { min(1, $0 * lift) }
            // Deep blues and purples are hard to read on dark, so they are mixed toward the word color.
            let l = 0.2126 * a[0] + 0.7152 * a[1] + 0.0722 * a[2]
            if l < 0.34 { let mix = (0.34 - l) / (0.9 - l); a = zip(a, t).map { $0 + ($1 - $0) * mix } }
            accent = CGColor(srgbRed: a[0], green: a[1], blue: a[2], alpha: 1)
        }
    }
}

func canvas(_ w: Int, _ h: Int, clear: Bool = false, data: UnsafeMutableRawPointer? = nil, row: Int? = nil) -> CGContext {
    CGContext(data: data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row ?? w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedFirst : .noneSkipFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
}

func smooth(_ x: Double) -> Double { let p = max(0, min(1, x)); return p * p * p * (p * (6 * p - 15) + 10) }
/// 1 before it starts, 0 when home, going a little past on the way.
func landing(_ x: Double) -> Double { x <= 0 ? 1 : x >= 1 ? 0 : -(2.15 * pow(x - 1, 3) + 1.15 * pow(x - 1, 2)) }
func line(_ s: String, _ size: Double, _ font: String, _ color: CGColor = .white, kern: Double = 0) -> (line: CTLine, width: Double) {
    let font = NSFont(name: font, size: size) ?? .systemFont(ofSize: size, weight: .heavy)
    let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor(cgColor: color)!, .kern: kern]))
    return (l, CTLineGetTypographicBounds(l, nil, nil, nil))
}
/// Words on up to `most` lines, as large as fits.
func fit(_ words: String, width: Double, height: Double, most: Int, font: String) -> (lines: [String], size: Double) {
    let all = words.split(separator: " ").map(String.init)
    guard !all.isEmpty else { return ([], 0) }
    // Joining the closest words first keeps very long names quick to try.
    var w = all
    while w.count > 10 { let i = w.indices.dropLast().min { w[$0].count + w[$0 + 1].count < w[$1].count + w[$1 + 1].count }!; w[i] += " " + w.remove(at: i + 1) }
    var best: (lines: [String], size: Double) = ([], 0)
    for mask in 0..<(1 << (w.count - 1)) where mask.nonzeroBitCount < most {
        var lines = [w[0]]
        for i in 1..<w.count { if mask >> (i - 1) & 1 == 1 { lines.append(w[i]) } else { lines[lines.count - 1] += " " + w[i] } }
        let size = min(width / max(1, lines.map { line($0, 100, font).width }.max()!) * 100, height / (Double(lines.count) * 0.98))
        if size > best.size { best = (lines, size) }
    }
    return best
}

let heavy = "AvenirNext-Heavy", demi = "AvenirNext-DemiBold", bold = "AvenirNext-Bold"

/// Something that can draw any frame of a video.
protocol MovingPicture: Sendable {
    var shape: VideoShape { get }
    var sound: VideoSound { get }
    func draw(_ frame: Int, in c: CGContext)
}

/// Draws any frame of the video. Frames don't depend on each other, so many can be drawn at once.
final class VideoPicture: MovingPicture, @unchecked Sendable {
    let shape: VideoShape, sound: VideoSound, colors: CoverColors
    private let W: Double, H: Double, u: Double
    /// Where the cover rests, and the column for the words.
    private let home: CGPoint, side: Double, x0: Double, room: Double, wave: (y: Double, half: Double)
    private struct Layer { let image: CGImage, rect: CGRect }
    /// Each song's words, drawn once: artist, genre and year, title, place in the list, with the moment each waits before it moves.
    private var words: [[(layer: Layer, base: Double, wait: Double)]] = []
    private var back: CGImage!, rest: Layer!, large: Layer!
    private let coverImage: CGImage, hasCover: Bool
    private let moves: Bool
    private let artist: String, album: String

    init(shape: VideoShape, sound: VideoSound, titles: [String], details: [String], album: String, artist: String, cover: CGImage?) {
        self.shape = shape; self.sound = sound; self.album = album; self.artist = artist
        colors = CoverColors(cover)
        hasCover = cover != nil
        (W, H) = (Double(shape.size.width), Double(shape.size.height)); u = 1
        // The genre and year take a line of their own, so the rest makes room when any song has them.
        let more = details.contains { !$0.isEmpty }
        switch shape {
        case .wide: home = CGPoint(x: W * 0.27, y: H / 2); side = 756; x0 = 960; room = 864; wave = (432, 162)
        case .square: home = CGPoint(x: 540, y: 706); side = 660; x0 = 210; room = 660; wave = more ? (80, 48) : (98, 58)
        case .tall: home = CGPoint(x: 540, y: 1220); side = 860; x0 = 110; room = 860; wave = (more ? 300 : 330, 130)
        }
        moves = sound.length > 10
        coverImage = cover ?? Self.plain(album, colors)
        let base: (artist: Double, title: Double, size: Double) = shape == .wide ? (more ? 672 : 648, more ? 742 : 718, 118) : shape == .square ? (more ? 182 : 186, 240, 84) : (more ? 512 : 510, 585, 112)
        for (i, title) in titles.enumerated() {
            var parts: [(layer: Layer, base: Double, wait: Double)] = []
            if !artist.isEmpty {
                let size = min(shape == .square ? 34 : 40, room / line(artist, 100, demi).width * 100)
                parts.append((text([artist], size, demi, colors.text.copy(alpha: 0.78)!, base.artist), base.artist, 0.05))
            }
            if !details[i].isEmpty {
                let y = shape == .wide ? 624.0 : shape == .square ? 143 : 462, size = min(shape == .square ? 24 : 30, room / line(details[i], 100, demi).width * 100)
                parts.append((text([details[i]], size, demi, colors.text.copy(alpha: 0.6)!, y), y, 0.03))
            }
            // One line if it stays large, otherwise two.
            var made = fit(title, width: room, height: base.size / 0.98, most: 1, font: heavy)
            if made.size < base.size * 0.62 { let two = fit(title, width: room, height: base.size * 1.5, most: 2, font: heavy); if two.size > made.size { made = two } }
            var size = min(made.size, base.size)
            let gap = shape == .wide ? 50.0 : shape == .square ? 22 : 34
            // Below the cover, a title on two lines leaves room for the place in the list.
            if shape != .wide, made.lines.count > 1 { size = min(size, (home.y - side / 2 - 32 - gap - base.title) / 1.72) }
            let top = base.title + Double(made.lines.count - 1) * size
            if !made.lines.isEmpty { parts.append((text(made.lines, size, heavy, colors.text, top), base.title, 0.08)) }
            if titles.count > 1 {
                let y = top + size * 0.72 + gap
                parts.append((text(["\(i + 1) OF \(titles.count)"], shape == .square ? 24 : 28, demi, colors.accent, y, kern: 3), y, 0.11))
            }
            words.append(parts)
        }
        back = blurred(shape.size.width / 2, shape.size.height / 2)
        rest = coverLayer(side); large = coverLayer(side * 1.24)
    }

    /// A stand-in for songs with no artwork: the album name on a dark square.
    static func plain(_ album: String, _ colors: CoverColors) -> CGImage {
        let c = canvas(1200, 1200)
        c.setFillColor(CGColor(srgbRed: 0.14, green: 0.13, blue: 0.14, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1200, height: 1200))
        let b = fit(album, width: 960, height: 800, most: 3, font: heavy), size = min(b.size, 260)
        var y = 600 + Double(b.lines.count) * size / 2 - size * 0.8
        for l in b.lines { c.textPosition = CGPoint(x: 120, y: y); CTLineDraw(line(l, size, heavy, colors.text).line, c); y -= size * 0.98 }
        return c.makeImage()!
    }

    /// Lines of words with a soft shadow. `y` is where the top line sits.
    private func text(_ lines: [String], _ size: Double, _ font: String, _ color: CGColor, _ y: Double, kern: Double = 0) -> Layer {
        let made = lines.map { line($0, size, font, color, kern: kern) }, pad = 24.0
        let low = (y - Double(lines.count - 1) * size - size * 0.35 - pad).rounded(.down), h = Int(y + size * 1.1 + pad - low)
        let c = canvas(Int((made.map(\.width).max() ?? 0) + 2 * pad) + 2, h, clear: true)
        c.setShadow(offset: CGSize(width: 0, height: -2), blur: 14, color: CGColor(gray: 0, alpha: 0.75))
        for (i, l) in made.enumerated() { c.textPosition = CGPoint(x: pad, y: y - low - Double(i) * size); CTLineDraw(l.line, c) }
        return Layer(image: c.makeImage()!, rect: CGRect(x: x0 - pad, y: low, width: Double(c.width), height: Double(h)))
    }

    private func blurred(_ w: Int, _ h: Int) -> CGImage {
        let c = canvas(w, h), W = Double(w), H = Double(h)
        c.setFillColor(CGColor(srgbRed: 0.12, green: 0.115, blue: 0.12, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard hasCover else { return c.makeImage()! }
        c.interpolationQuality = .high
        let cw = Double(coverImage.width), ch = Double(coverImage.height), s = max(W / cw, H / ch)
        c.draw(coverImage, in: CGRect(x: (W - cw * s) / 2, y: (H - ch * s) / 2, width: cw * s, height: ch * s))
        let i = CIImage(cgImage: c.makeImage()!), out = i.clampedToExtent().applyingGaussianBlur(sigma: min(W, H) * 0.045).cropped(to: i.extent)
        return CIContext().createCGImage(out, from: i.extent) ?? c.makeImage()!
    }

    /// The cover and its shadow, centered on zero. An almost square cover fills the square; any other shape is kept whole.
    private func coverLayer(_ size: Double) -> Layer {
        let pad = 64.0, all = Int(size + 2 * pad), c = canvas(all, all, clear: true)
        drawCover(c, CGRect(x: (Double(all) - size) / 2, y: (Double(all) - size) / 2, width: size, height: size), shadow: 50)
        return Layer(image: c.makeImage()!, rect: CGRect(x: -Double(all) / 2, y: -Double(all) / 2, width: Double(all), height: Double(all)))
    }
    private func drawCover(_ c: CGContext, _ r: CGRect, shadow: Double) {
        let ratio = Double(coverImage.width) / Double(coverImage.height)
        var box = r
        if ratio > 1.06 { box = r.insetBy(dx: 0, dy: (r.height - r.width / ratio) / 2) } else if ratio < 0.94 { box = r.insetBy(dx: (r.width - r.height * ratio) / 2, dy: 0) }
        c.saveGState(); c.interpolationQuality = .high
        c.setShadow(offset: CGSize(width: 0, height: -shadow / 5), blur: shadow, color: CGColor(gray: 0, alpha: 0.7)); c.draw(coverImage, in: box)
        c.restoreGState()
    }

    // MARK: Movement

    private static let kickAt = -0.22
    /// The cover's turn in degrees, counterclockwise up, `s` seconds from a song change: a small wind up, the kick, then it settles.
    static func kick(_ s: Double) -> Double {
        let k = s - kickAt
        if k < -0.32 { return 0 }
        if k < 0 { let p = (k + 0.32) / 0.32; return -2.5 * p * p * (3 - 2 * p) }
        if k < 0.13 { let p = k / 0.13; return -2.5 + 11.5 * (1 - pow(1 - p, 2)) }
        let q = k - 0.13
        return q > 2 ? 0 : 9 * exp(-q * 5.2) * cos(2 * .pi * 1.55 * q)
    }
    private static func leaving(_ s: Double, _ wait: Double) -> Double { let k = (s - kickAt - 0.07 - wait) / 0.42; return k <= 0 ? 0 : min(1, 0.55 * k + 0.45 * k * k) }
    private static func arriving(_ s: Double, _ wait: Double) -> Double { landing((s - kickAt - 0.24 - wait) / 0.62) }

    /// The opening and the ending. `out` is 0 with the cover in the middle and 1 when it is home, `hidden` is 1 while the words are behind the cover.
    private func pose(_ t: Double, _ wait: Double = 0) -> (out: Double, scale: Double, lean: Double, hidden: Double, light: Double) {
        guard moves else { return (1, 1, 0, 0, 1) }
        let left = sound.length - t
        if left < 4 {
            return (1 - smooth((2.7 - left) / 1.0), 1 + 0.24 * smooth((2.7 - left) / 1.1), 0, smooth((3.1 - wait - left) / 0.7), 1 - smooth((0.9 - left) / 0.75))
        }
        guard t < 5 else { return (1, 1, 0, 0, 1) }
        let x = t - 1.5, p = smooth(x * 0.55) / smooth(0.55) - 1
        let out = x <= 0 ? 0 : x < 1 ? 1 + 1.9 * p * p * p + 0.9 * p * p : 1
        let lean = x <= -0.3 ? 0 : x < 0 ? -2 * smooth((x + 0.3) / 0.3) : (-2 + 7.5 * smooth(x / 0.35)) * (x < 0.35 ? 1 : exp(-(x - 0.35) * 5) * cos(2 * .pi * 1.3 * (x - 0.35)))
        return (out, 1.24 - 0.24 * smooth(x / 0.8), lean, landing((x - 0.40 - wait) / 0.75), smooth(t / 0.7))
    }

    // MARK: Drawing

    func draw(_ frame: Int, in c: CGContext) {
        let t = Double(frame) / Double(VideoSound.fps), b = sound.bass(t) * 0.5, p = pose(t)
        let middle = CGPoint(x: W / 2 + (home.x - W / 2) * p.out, y: H / 2 + (home.y - H / 2) * p.out)
        let song = max(0, (sound.starts.lastIndex { $0 <= t } ?? 0))
        let all = CGRect(x: 0, y: 0, width: W, height: H)
        guard p.light > 0 else { c.setFillColor(CGColor(gray: 0, alpha: 1)); return c.fill(all) }

        // The blurred cover swells and brightens with the bass, with a glow behind the cover.
        let z = 1.03 + 0.10 * b
        // All of it is soft, so it is drawn at half the size and enlarged once, which takes far less work than full-size layers.
        let soft = canvas(shape.size.width / 2, shape.size.height / 2)
        soft.scaleBy(x: 0.5, y: 0.5); soft.interpolationQuality = .low
        soft.draw(back, in: CGRect(x: W * (1 - z) / 2, y: H * (1 - z) / 2, width: W * z, height: H * z))
        soft.setFillColor(CGColor(srgbRed: 0.05, green: 0.04, blue: 0.045, alpha: colors.dim - 0.30 * b)); soft.fill(all)
        glow(soft, middle, side * (1.03 + 0.23 * b), 0.5 * b)
        c.interpolationQuality = .low
        c.draw(soft.makeImage()!, in: all)

        // Words go under the cover.
        let levels = sound.levels(frame)
        c.saveGState()
        if shape == .wide { c.clip(to: CGRect(x: middle.x, y: 0, width: W - middle.x, height: H)) }
        for i in max(0, song - 1)...min(words.count - 1, song + 1) {
            let since = t - sound.starts[i], until = i + 1 < sound.starts.count ? t - sound.starts[i + 1] : -.infinity
            guard until < 1.5, since > -1 || i == 0 else { continue }
            func shift(_ wait: Double) -> (dx: Double, dy: Double, turn: Double)? {
                let hidden = pose(t, wait).hidden
                if hidden >= 1 { return nil }
                if hidden != 0 { return shape == .wide ? (-hidden * (room + side * 0.14 + 40), 0, 0) : (0, hidden * (home.y - side / 2 - wave.y + wave.half + 30), 0) }
                let go = Self.leaving(until, wait)
                if go >= 1 { return nil }
                if go > 0 { return (go * (W * 1.06 - x0), 0, go * 9) }
                let come = i == 0 ? 0 : Self.arriving(since, wait)
                if come >= 1 { return nil }
                return (-come * (shape == .wide ? room + side * 0.12 : x0 + room + 40), 0, 0)
            }
            func part(_ wait: Double, _ y: Double, _ body: () -> Void) {
                guard let m = shift(wait) else { return }
                c.saveGState(); c.interpolationQuality = m.turn == 0 ? .low : .medium
                c.translateBy(x: x0 + m.dx, y: y + m.dy); c.rotate(by: m.turn * .pi / 180); c.translateBy(x: -x0, y: -y); body(); c.restoreGState()
            }
            part(0, wave.y) { bars(c, levels, CGRect(x: x0, y: wave.y - wave.half, width: room, height: wave.half * 2), colors.text, shadow: true) }
            for w in words[i] { part(w.wait, w.base) { c.draw(w.layer.image, in: w.layer.rect) } }
        }
        c.restoreGState()

        // The cover, with the nearest song change's kick.
        var turn = 0.0
        for i in [song, song + 1] where i > 0 && i < sound.starts.count { let k = Self.kick(t - sound.starts[i]); if abs(k) > abs(turn) { turn = k } }
        let r = sound.rattle(t), layer = p.scale == 1 ? rest! : large!, s = p.scale == 1 ? 1 : p.scale / 1.24
        c.saveGState()
        c.interpolationQuality = p.scale == 1 ? .medium : .high
        c.translateBy(x: middle.x + max(0, turn) / 9 * 28 + r.x * 3, y: middle.y + r.y * 2.5); c.rotate(by: (turn + p.lean + r.turn * 0.275) * .pi / 180); c.scaleBy(x: s, y: s)
        c.draw(layer.image, in: layer.rect)
        c.restoreGState()

        progress(c, t, width: W, y: 10, height: 8, gap: 4)
        if p.light < 1 { c.setFillColor(CGColor(gray: 0, alpha: 1 - p.light)); c.fill(all) }
    }

    /// How far along the album is, with a gap at each song.
    private func progress(_ c: CGContext, _ t: Double, width: Double, y: Double, height: Double, gap: Double) {
        for (i, start) in sound.starts.enumerated() {
            let end = i + 1 < sound.starts.count ? sound.starts[i + 1] : sound.length
            let a = start / sound.length * width, e = end / sound.length * width, seg = CGRect(x: a + gap / 2, y: y, width: max(1, e - a - gap), height: height)
            c.setFillColor(colors.text.copy(alpha: 0.28)!); c.fill(seg)
            if t > start { c.setFillColor(colors.accent); c.fill(CGRect(x: seg.minX, y: seg.minY, width: seg.width * min(1, (t - start) / (end - start)), height: seg.height)) }
        }
    }
    private func glow(_ c: CGContext, _ at: CGPoint, _ radius: Double, _ alpha: Double) {
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [colors.accent.copy(alpha: alpha)!, colors.accent.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        c.drawRadialGradient(g, startCenter: at, startRadius: 0, endCenter: at, endRadius: radius, options: [])
    }
    /// The same on both sides, with the lows in the middle.
    private func bars(_ c: CGContext, _ levels: [Double], _ r: CGRect, _ color: CGColor, shadow: Bool) {
        let m = levels.count * 2, step = r.width / Double(m), w = step * 0.62
        let path = CGMutablePath(), under = CGMutablePath()
        for i in 0..<m {
            let half = max(0.025, levels[i < m / 2 ? m / 2 - 1 - i : i - m / 2]) * r.height / 2, box = CGRect(x: r.minX + Double(i) * step + (step - w) / 2, y: r.midY - half, width: w, height: half * 2)
            path.addRoundedRect(in: box, cornerWidth: min(w / 2, half), cornerHeight: min(w / 2, half))
            under.addRect(box.insetBy(dx: -2.5, dy: -2.5))
        }
        if shadow { c.setFillColor(CGColor(gray: 0, alpha: 0.22)); c.addPath(under); c.fillPath() }
        c.setFillColor(color); c.addPath(path); c.fillPath()
    }

    /// The picture for the video's thumbnail, 3840 × 2160: tilted cover, names, a tag for a whole record, a faint wave, and the progress bar at 30%.
    func thumbnail() -> CGImage {
        let c = canvas(3840, 2160)
        c.interpolationQuality = .high
        c.draw(blurred(1280, 720), in: CGRect(x: 0, y: 0, width: 3840, height: 2160))
        c.scaleBy(x: 3, y: 3)
        c.setFillColor(CGColor(srgbRed: 0.05, green: 0.04, blue: 0.045, alpha: colors.dim - 0.11)); c.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        glow(c, CGPoint(x: 380, y: 360), 620, 0.7)
        bars(c, sound.levels(sound.fullest), CGRect(x: 20, y: 60, width: 1300, height: 600), colors.text.copy(alpha: 0.13)!, shadow: false)
        c.saveGState(); c.translateBy(x: 372, y: 360); c.rotate(by: 6 * .pi / 180); drawCover(c, CGRect(x: -294, y: -294, width: 588, height: 588), shadow: 46 * 3); c.restoreGState()
        progress(c, sound.length * 0.3, width: 1280, y: 0, height: 14, gap: 4)

        let x = 744.0, width = 492.0, name = album
        let b = fit(name, width: width, height: 380, most: 3, font: heavy), small = artist.isEmpty ? 0 : min(58, width / line(artist, 100, bold).width * 100)
        let size = min(b.size, 190)
        var y = 366 + (Double(b.lines.count) * size * 0.98 + small * 1.35) / 2 - size * 0.8
        c.setShadow(offset: CGSize(width: 0, height: -6), blur: 42, color: CGColor(gray: 0, alpha: 0.75))
        func put(_ s: String, _ size: Double, _ font: String, _ color: CGColor, _ x: Double, _ y: Double, kern: Double = 0) { c.textPosition = CGPoint(x: x, y: y); CTLineDraw(line(s, size, font, color, kern: kern).line, c) }
        let kind = recordKind(songs: sound.starts.count, length: sound.length).uppercased()
        if !kind.isEmpty { put(kind, 34, heavy, colors.accent, x + 4, y + size * 0.8 + 26, kern: 4) }
        for l in b.lines { put(l, size, heavy, colors.text, x, y); y -= size * 0.98 }
        if small > 0 { put(artist, small, bold, colors.text.copy(alpha: 0.88)!, x + 4, y + size * 0.98 - small * 1.45) }
        return c.makeImage()!
    }
}
