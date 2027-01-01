import AVFoundation

/// A stretch of a song.
public struct TeaserPart: Sendable, Equatable {
    public var start: Double, length: Double
    public init(start: Double, length: Double) { self.start = start; self.length = length }
}

/// One song read once, for finding its most exciting part and for the moving preview.
public struct SongMap: Sendable {
    let sound: VideoSound
    public var length: Double { sound.length }
    private let beat: Double, bar: Double
    private var loud: [Double], low: [Double], high: [Double], flux: [Double]
    private static let fps = Double(VideoSound.fps)

    /// The tempo is worked out from the sound when it isn't known.
    public init(_ url: URL, bpm known: Double? = nil) throws {
        sound = try VideoSound([SideSong(url: url, title: "")]) { _ in }
        let tempo = try known ?? detectTempoKey(url).bpm ?? 90, beat = 60 / max(30, tempo)
        let m = VideoSound.bands, bars = sound.bars, n = bars.count / m, whole = sound.length
        var loud = [Double](repeating: 0, count: n), flux = loud, low = loud, high = loud
        for f in 0..<n {
            var s = 0.0, l = 0.0, h = 0.0, d = 0.0, ld = 0.0
            for b in 0..<m {
                let v = Double(bars[f * m + b])
                s += v
                if b < 9 { l += v }
                if b > 17 { h += v }
                if f > 0 { let up = max(0, v - Double(bars[(f - 1) * m + b])); d += up; if b < 9 { ld += up } }
            }
            loud[f] = s / Double(m); low[f] = l / 9; high[f] = h / Double(m - 18); flux[f] = d / Double(m) + ld / 9
        }
        // Where the beats fall, and which of them starts a bar.
        func comb(_ step: Double, _ phase: Double) -> Double {
            var t = phase, s = 0.0, k = 0.0
            while t < whole {
                let i = Int((t * Self.fps).rounded())
                if i < n { s += max(flux[i], i + 1 < n ? flux[i + 1] : 0) }
                k += 1; t += step
            }
            return s / max(1, k)
        }
        let phases = stride(from: 0, to: beat, by: 1 / Self.fps / 2).map { (at: $0, hit: comb(beat, $0)) }
        let phase = phases.max { $0.hit < $1.hit }!.at
        self.beat = beat
        bar = (0..<4).map { phase + Double($0) * beat }.map { (at: $0, hit: comb(beat * 4, $0)) }.max { $0.hit < $1.hit }!.at
        (self.loud, self.low, self.high, self.flux) = (loud, low, high, flux)
    }

    /// As many whole bars as fit in `seconds`.
    private func bars(in seconds: Double) -> Int { max(1, Int(seconds / (beat * 4) + 0.03)) }
    private func size(_ seconds: Double) -> Double { min(length, Double(bars(in: seconds)) * beat * 4) }

    /// The tempo is never perfect, so the start moves to the hit it is next to, a hair before it.
    private func settle(_ t: Double) -> Double {
        let i = Int((t * Self.fps).rounded()), near = max(0, i - 3)...max(0, min(flux.count - 1, i + 3))
        guard near.upperBound < flux.count, let best = near.max(by: { flux[$0] < flux[$1] }) else { return max(0, t) }
        return max(0, Double(best) / Self.fps - 0.03)
    }

    /// The part that starts on the beat nearest to `start`.
    public func part(near start: Double, seconds: Double) -> TeaserPart {
        let size = size(seconds), last = max(0, length - size)
        let onBeat = bar + ((min(start, last) - bar) / beat).rounded() * beat
        return TeaserPart(start: min(last, start <= 0.05 ? 0 : settle(onBeat)), length: size)
    }

    /// Up to three parts of whole bars that don't overlap much, best first. What counts is how loud and full a part is, how much it
    /// lifts over what came before, how often it comes back, as a hook does, and how busy it is.
    public func best(_ seconds: Double) -> [TeaserPart] {
        let m = VideoSound.bands, bars = sound.bars, fps = Self.fps, n = loud.count, barLength = beat * 4
        let count = self.bars(in: seconds), length = Double(count) * barLength, total = Int((self.length - bar) / barLength)
        guard total > count else { return [TeaserPart(start: 0, length: size(seconds))] }
        func mean(_ x: [Double], _ a: Double, _ b: Double) -> Double { let i = max(0, Int(a * fps)), j = min(n, Int(b * fps)); return i < j ? x[i..<j].reduce(0, +) / Double(j - i) : 0 }
        // Each bar's shape in eighths, to find the parts that come back.
        let shapes = (0..<total).map { k -> [Double] in
            var v: [Double] = []
            for e in 0..<8 {
                let a = Int((bar + Double(k) * barLength + Double(e) * barLength / 8) * fps), b = min(n, a + max(1, Int(barLength / 8 * fps)))
                for q in 0..<m { var s = 0.0; for f in a..<max(a + 1, b) where f < n { s += Double(bars[f * m + q]) }; v.append(s) }
            }
            let middle = v.reduce(0, +) / Double(v.count)
            v = v.map { $0 - middle }
            let size = sqrt(v.reduce(0) { $0 + $1 * $1 }) + 1e-9
            return v.map { $0 / size }
        }
        // How alike any two bars are.
        let alike = shapes.map { a in shapes.map { b in var s = 0.0; for i in a.indices { s += a[i] * b[i] }; return s } }
        struct Row { var k: Int, e, lift, back, busy: Double }
        var rows: [Row] = []
        for k in 0...(total - count) {
            let a = bar + Double(k) * barLength, b = a + length
            let e = mean(loud, a, b) + 0.5 * mean(low, a, b) + 0.5 * mean(high, a, b), first = mean(loud, a, a + barLength * 2) + 0.5 * mean(low, a, a + barLength * 2)
            let before = mean(loud, a - barLength * 2, a) + 0.5 * mean(low, a - barLength * 2, a)
            var back: [Double] = []
            for j in 0...(total - count) where abs(j - k) >= count { back.append((0..<count).reduce(0.0) { $0 + alike[k + $1][j + $1] } / Double(count)) }
            rows.append(Row(k: k, e: e, lift: max(0, first - before), back: back.sorted(by: >).prefix(2).reduce(0, +) / 2, busy: mean(flux, a, b)))
        }
        /// How far each row stands out from the others.
        func stands(_ v: [Double]) -> [Double] {
            let middle = v.reduce(0, +) / Double(v.count), spread = sqrt(v.reduce(0) { $0 + ($1 - middle) * ($1 - middle) } / Double(v.count)) + 1e-9
            return v.map { ($0 - middle) / spread }
        }
        let e = stands(rows.map(\.e)), lift = stands(rows.map(\.lift)), back = stands(rows.map(\.back)), busy = stands(rows.map(\.busy))
        var all = rows.indices.map { (start: bar + Double(rows[$0].k) * barLength, score: e[$0] + 0.55 * lift[$0] + 0.5 * back[$0] + 0.35 * busy[$0]) }.sorted { $0.score > $1.score }
        var out: [TeaserPart] = []
        while let first = all.first, out.count < 3 {
            out.append(TeaserPart(start: min(self.length - length, settle(first.start)), length: length))
            all.removeAll { abs($0.start - first.start) < length * 0.75 }
        }
        return out
    }
}
