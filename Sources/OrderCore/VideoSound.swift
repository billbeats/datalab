import Accelerate
import AVFoundation

/// What the video's pictures follow in the sound: the bars, the bass that breathes, and the bass hits that rattle the cover.
struct VideoSound: Sendable {
    static let fps = 30, rate = 48000.0, bands = 36
    private static let bassRate = 60
    let starts: [Double], length: Double
    private var bars: [Float] = []
    private var breath: [Float] = []
    private var hits: [(at: Double, size: Double)] = []

    var frames: Int { Int((length * Double(Self.fps)).rounded(.up)) }

    /// Reads every song once.
    init(_ songs: [SideSong], progress: (Double) -> Void) throws {
        let size = 4096, half = size / 2, bassSize = 2048, m = Self.bands
        let fft = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        let bassWindow = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: bassSize, isHalfWindow: false)
        // Each bar is a slice of the range from 45 Hz to 12 kHz, tipped up so the highs show as well as the lows.
        let slices = (0..<m).map { b -> (from: Int, to: Int, tilt: Float) in
            let f0 = 45 * pow(12000 / 45, Double(b) / Double(m)), f1 = 45 * pow(12000 / 45, Double(b + 1) / Double(m))
            let a = Int(f0 / Self.rate * Double(size))
            return (a, min(half, max(a + 1, Int(f1 / Self.rate * Double(size)))), Float(3.6 * log2(f0 / 200)))
        }
        var re = [Float](repeating: 0, count: half), im = re, mag = re
        var found: [Float] = [], bass: [Float] = []

        let run = try JoinedReader(songs.map(\.url), .wav24, rate: Self.rate)
        // The sound not yet used, starting at sample `at`, with half a window of silence before the start.
        var mono = [Float](repeating: 0, count: half), low = mono, at = -half
        let k = Float(1 - exp(-2 * Double.pi * 110 / Self.rate)); var a: Float = 0, b: Float = 0, c: Float = 0

        func use(upTo end: Int) {
            while true {
                let from = found.count / m * Int(Self.rate) / Self.fps - half
                guard from + size <= end else { break }
                let x = vDSP.multiply(mono[(from - at)..<(from - at + size)], window)
                re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { q in
                    var s = DSPSplitComplex(realp: r.baseAddress!, imagp: q.baseAddress!)
                    x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(half)) }
                    fft.forward(input: s, output: &s)
                    vDSP_zvabs(&s, 1, &mag, 1, vDSP_Length(half))
                } }
                for s in slices {
                    let db = 20 * log10(vDSP.maximum(mag[s.from..<s.to]) / Float(half) + 1e-9) + s.tilt
                    found.append(max(0, min(1, (db + 46) / 40)))
                }
            }
            while true {
                let from = bass.count * Int(Self.rate) / Self.bassRate - bassSize / 2
                guard from + bassSize <= end else { break }
                bass.append(vDSP.rootMeanSquare(vDSP.multiply(low[(from - at)..<(from - at + bassSize)], bassWindow)))
            }
            let next = min(found.count / m * Int(Self.rate) / Self.fps - half, bass.count * Int(Self.rate) / Self.bassRate - bassSize / 2)
            if next - at > 65536 { mono.removeFirst(next - at); low.removeFirst(next - at); at = next }
        }
        func add(_ x: Float) { a += k * (x - a); b += k * (a - b); c += k * (b - c); mono.append(x); low.append(c) }

        func read() throws -> AVAudioPCMBuffer? {
            do { return try run.read() } catch { throw SideError(title: songs[run.index].title, reason: error) }
        }
        while let buffer = try read() {
            try Task.checkCancellation()
            let l = buffer.floatChannelData![0], r = buffer.floatChannelData![1]
            for i in 0..<Int(buffer.frameLength) { add((l[i] + r[i]) / 2) }
            use(upTo: at + mono.count)
            progress(run.progress)
        }
        guard run.frames > 0 else { throw CocoaError(.fileReadCorruptFile) }
        for _ in 0..<size { add(0) }
        use(upTo: at + mono.count)

        starts = run.starts.map { Double($0) / Self.rate }
        length = Double(run.frames) / Self.rate
        bars = found
        follow(bass)
    }

    private mutating func follow(_ bass: [Float]) {
        func loud(_ part: ArraySlice<Float>) -> Float { part.isEmpty ? 0 : part.sorted()[Int(Double(part.count - 1) * 0.97)] }
        let album = loud(bass[...])
        var v: Float = 0, last = -1.0, song = -1, top: Float = 1
        for i in bass.indices {
            let at = Double(i) / Double(Self.bassRate)
            if song + 1 < starts.count, at >= starts[song + 1] {
                song += 1
                let end = song + 1 < starts.count ? Int(starts[song + 1] * Double(Self.bassRate)) : bass.count
                // Each song moves to its own bass, but one with hardly any stays calm.
                top = max(loud(bass[i..<max(i, min(end, bass.count))]), album * 0.35, 1e-4)
            }
            let want = pow(min(1, bass[i] / top), 1.3)
            v += (want - v) * (want > v ? 0.17 : 0.06)
            breath.append(v)
            // A hit is a fast rise. A held bass note is not one.
            if i >= 6, i + 1 < bass.count, bass[i] >= bass[i + 1], at - last > 0.16 {
                let rise = Double((bass[i] - bass[(i - 6)..<i].min()!) / top)
                if rise > 0.35 { hits.append((at - 0.03, min(1, rise))); last = at }
            }
        }
    }

    /// The height of each bar, 0 to 1. Bars jump up and fall back slowly.
    func levels(_ frame: Int) -> [Double] {
        let m = Self.bands, last = bars.count / m - 1
        var out = [Float](repeating: 0, count: m)
        for k in 0..<9 where frame - k >= 0 {
            let g = pow(Float(0.86), Float(k)), row = min(last, frame - k) * m
            for i in 0..<m { out[i] = max(out[i], bars[row + i] * g) }
        }
        return (0..<m).map { Double(out[max(0, $0 - 1)] + 2 * out[$0] + out[min(m - 1, $0 + 1)]) / 4 }
    }

    /// The bass, 0 to 1, smoothed so it moves like a breath and never flickers.
    func bass(_ t: Double) -> Double {
        let x = max(0, min(Double(breath.count - 2), (t + 0.05) * Double(Self.bassRate))), i = Int(x)
        guard breath.count > 1 else { return 0 }
        return Double(breath[i]) + Double(breath[i + 1] - breath[i]) * (x - Double(i))
    }

    /// How far a bass hit shakes the cover, about -1 to 1 each way. It dies out in about a quarter of a second.
    func rattle(_ t: Double) -> (x: Double, y: Double, turn: Double) {
        var o = (x: 0.0, y: 0.0, turn: 0.0), lo = 0, hi = hits.count
        while lo < hi { let mid = (lo + hi) / 2; if hits[mid].at < t - 0.45 { lo = mid + 1 } else { hi = mid } }
        while lo < hits.count, hits[lo].at <= t {
            let s = t - hits[lo].at, e = hits[lo].size * exp(-s * 11) * min(1, s / 0.015), side = lo % 2 == 0 ? 1.0 : -1
            o.x += side * e * cos(2 * .pi * 11 * s); o.y += e * cos(2 * .pi * 8.5 * s + 0.6); o.turn += side * e * cos(2 * .pi * 9.5 * s + 0.3)
            lo += 1
        }
        return o
    }
    var hitTimes: [Double] { hits.map(\.at) }

    /// The fullest looking frame, away from the start and end, for the thumbnail.
    var fullest: Int {
        let last = bars.count / Self.bands - 1
        return stride(from: last / 5, through: last * 4 / 5, by: 5).max { a, b in levels(a).reduce(0, +) < levels(b).reduce(0, +) } ?? 0
    }
}
