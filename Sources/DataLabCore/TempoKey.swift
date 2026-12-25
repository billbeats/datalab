import Accelerate
import CKeyFinder
import Foundation

/// A song's tempo and key, worked out from its sound. The tempo method is StemLab's (stemsort/tempokey.py); the key comes
/// from libkeyfinder. Serato's own method is private, so both were checked against songs Serato had analyzed; the counts are in README.md.
public struct TempoKey: Sendable, Equatable {
    /// Nil when no beat could be found.
    public var bpm: Double?
    /// Written the way music tags write it: "F", "Bbm". Nil when there is nothing but silence.
    public var key: String?

    public init(bpm: Double?, key: String?) { self.bpm = bpm; self.key = key }

    public static func text(_ bpm: Double) -> String {
        bpm == bpm.rounded() ? String(Int(bpm)) : String(format: "%.1f", bpm)
    }
}

public func detectTempoKey(_ url: URL) throws -> TempoKey {
    let rate = 44100.0
    let reader = try SongReader(url: url, sampleRate: rate)
    let search = key_search_new(UInt32(rate))
    var found: String?, beats = Onsets(), low: [Float] = [], part: [Float] = [], heard = 0
    func hand() {
        key_search_add(search, part, UInt32(part.count))
        // Half the rate is plenty for the beat.
        for i in 0..<part.count / 2 { low.append((part[2 * i] + part[2 * i + 1]) / 2) }
        heard += low.count
        beats.add(low)
        low.removeAll(keepingCapacity: true)
        part.removeAll(keepingCapacity: true)
    }
    do {
        defer { found = key_search_finish(search).map { String(cString: $0) } }
        // Ten seconds at a time, so a song never has to be held in memory whole.
        while heard < Int(rate / 2) * 600, let buffer = try reader.read(frames: 32768) {
            let n = Int(buffer.frameLength), c = buffer.floatChannelData!
            for i in 0..<n { part.append((c[0][i] + c[1][i]) / 2) }
            if part.count >= Int(rate) * 10 { hand() }
        }
        hand()
    }
    return TempoKey(bpm: tempo(beats.flux, rate / 2), key: found)
}

/// Calls `body` with the size of each frequency in each window of the sound.
private func spectra(_ x: [Float], size: Int, hop: Int, _ body: ([Float]) -> Void) {
    guard x.count >= size else { return }
    let log2n = vDSP_Length(log2(Double(size))), half = size / 2
    guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return }
    defer { vDSP_destroy_fftsetup(setup) }
    let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size - 1))) }
    var frame = [Float](repeating: 0, count: size)
    var real = [Float](repeating: 0, count: half), imag = real, out = [Float](repeating: 0, count: half + 1)
    x.withUnsafeBufferPointer { x in
        for start in stride(from: 0, through: x.count - size, by: hop) {
            vDSP_vmul(x.baseAddress! + start, 1, window, 1, &frame, 1, vDSP_Length(size))
            real.withUnsafeMutableBufferPointer { re in imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                frame.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                let last = abs(im[0])
                im[0] = 0
                vDSP_zvabs(&split, 1, &out, 1, vDSP_Length(half))
                out[half] = last
            } }
            // vDSP's result is twice the usual size.
            vDSP.multiply(0.5, out, result: &out)
            body(out)
        }
    }
}

/// How much louder each frequency gets from one moment to the next, which jumps at every hit.
private struct Onsets {
    static let hop = 256
    var flux: [Float] = []
    private var last: [Float]?, waiting: [Float] = []

    mutating func add(_ x: [Float]) {
        waiting += x
        var done = 0
        spectra(waiting, size: 1024, hop: Self.hop) { now in
            let level = vForce.log1p(vDSP.multiply(100, now))
            if let last { flux.append(vDSP.sum(vDSP.threshold(vDSP.subtract(level, last), to: 0, with: .clampToThreshold))) }
            last = level
            done += Self.hop
        }
        waiting.removeFirst(done)
    }
}

private func tempo(_ flux: [Float], _ rate: Double) -> Double? {
    let perSecond = rate / Double(Onsets.hop)
    let n = flux.count
    guard Double(n) >= perSecond * 8 else { return nil }
    // Take away the slow drift, leaving the hits.
    var sums = [0.0]
    for v in flux { sums.append(sums.last! + Double(v)) }
    var hits = (0..<n).map { i in Float(max(0, Double(flux[i]) - (sums[min(n, i + 8)] - sums[max(0, i - 8)]) / 16)) }
    guard hits.contains(where: { $0 > 0 }) else { return nil }
    hits = vDSP.add(-vDSP.mean(hits), hits)

    // How well the hits line up with themselves a given time later.
    let far = min(n, Int(32 * 60 * perSecond / 58) + 2)
    var match = [Double](repeating: 0, count: far)
    hits.withUnsafeBufferPointer { h in
        for lag in 0..<far {
            var dot: Float = 0
            vDSP_dotpr(h.baseAddress!, 1, h.baseAddress! + lag, 1, &dot, vDSP_Length(n - lag))
            match[lag] = Double(dot)
        }
    }
    let whole = match[0] > 0 ? match[0] : 1
    func at(_ lag: Double) -> Double {
        let i = Int(lag)
        guard i + 1 < far else { return match[far - 1] / whole }
        return (match[i] + (lag - Double(i)) * (match[i + 1] - match[i])) / whole
    }
    let beat = 60 * perSecond
    // A gentle lean toward hip-hop tempos settles most half or double cases.
    func score(_ b: Double) -> Double {
        (at(beat / b) + 0.5 * at(2 * beat / b) + 0.25 * at(4 * beat / b)) * exp(-0.5 * pow(log2(b / 95) / 0.9, 2))
    }
    let rough = stride(from: 60.0, through: 180, by: 0.5).max { score($0) < score($1) }!
    let steps = [1.0, 2, 4, 8, 16, 32].filter { $0 * beat / rough < Double(n) * 0.5 }
    func fine(_ b: Double) -> Double { steps.reduce(0) { $0 + at($1 * beat / b) } }
    var best = (0...150).map { rough - 1.5 + Double($0) * 0.02 }.max { fine($0) < fine($1) }!
    // Songs this slow are nearly always counted at double, which is also how Serato reads them.
    if best < 68 { best *= 2 }
    // Most sessions are made at a whole number.
    return abs(best - best.rounded()) <= 0.15 ? best.rounded() : (best * 10).rounded() / 10
}
