import Accelerate
import AVFoundation

/// The six tone ranges MasterLab uses.
public enum Band: Int, CaseIterable, Sendable {
    case sub, bass, lowMid, mid, highMid, high
    public var name: String { ["Sub", "Bass", "Low-mid", "Mid", "High-mid", "High"][rawValue] }
    public var hz: ClosedRange<Double> { [20...60, 60...250, 250...500, 500...2000, 2000...6000, 6000...20000][rawValue] }
}

/// What MasterLab measures about a finished mix. A value is nil when it can't be measured, such as stereo width in a mono file.
public struct Mix: Sendable, Equatable {
    public var loudness, truePeak: Double?
    /// True peak minus the loudest 3 seconds. Lower means more squashed.
    public var punch: Double?
    /// How far the quiet and loud parts are apart (EBU Tech 3342).
    public var range: Double?
    /// Sides against middle, in dB. Higher is wider.
    public var width: Double?
    /// How alike left and right are, 1 to -1: the whole song, then below 120 Hz.
    public var correlation, lowEnd: Double?
    /// Loudness lost when played in mono.
    public var monoLoss: Double?
    public var clipped = 0
    /// Level of each tone range against the song's own loudness, in the order of `Band`.
    public var bands: [Double?] = Array(repeating: nil, count: 6)
    /// Sides against middle in each tone range, in dB, no lower than `monoFloor`.
    public var widths: [Double?] = Array(repeating: nil, count: 6)
    /// Level at each point of `toneHz`, against the song's own loudness.
    public var tone: [Double?] = Array(repeating: nil, count: toneHz.count)
    public init() {}
}

/// Six points an octave from 20 Hz to 18 kHz, the same as MasterLab's spectrum.
public let toneHz: [Double] = (0..<60).map { 20 * exp2(Double($0) / 6) }
public let monoFloor = -60.0

/// Measures a mix in one pass, the way MasterLab does (core/src/analysis there).
struct MixMeter {
    private static let size = 8192, hop = 4096
    private let rate: Double
    private let fft = vDSP.FFT(log2n: 13, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window: [Float] = (0..<8192).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / 8192)) }
    private var waiting: [[Float]] = [[], []]
    private var frames = 0
    /// Power per frequency: left, right, and what they share.
    private var ll = [Double](repeating: 0, count: 4096), rr = [Double](repeating: 0, count: 4096), lr = [Double](repeating: 0, count: 4096)
    private var sumLL = 0.0, sumRR = 0.0, sumLR = 0.0
    private var clipped = 0
    /// Finds the peaks between samples by filling in three points between each pair.
    private let between: [[Float]] = (1...3).map { phase in
        (0..<12).map { tap in
            let j = Double(tap * 4 + phase), m = (j - 24) * .pi / 4
            return Float((m == 0 ? 1 : sin(m) / m) * 0.5 * (1 - cos(2 * .pi * j / 48)))
        }.reversed()
    }
    private var tails = [[Float]](repeating: [Float](repeating: 0, count: 11), count: 2)
    private var peak: Float = 0

    init(sampleRate: Double) { rate = sampleRate }

    mutating func process(_ buffer: AVAudioPCMBuffer) {
        let n = Int(buffer.frameLength), c = buffer.floatChannelData!
        guard n > 0 else { return }
        func dot(_ a: Int, _ b: Int) -> Double {
            var out: Float = 0
            vDSP_dotpr(c[a], 1, c[b], 1, &out, vDSP_Length(n))
            return Double(out)
        }
        sumLL += dot(0, 0); sumRR += dot(1, 1); sumLR += dot(0, 1)
        for side in 0..<2 {
            let now = UnsafeBufferPointer(start: c[side], count: n)
            let top = vDSP.maximumMagnitude(now)
            peak = max(peak, top)
            // Just under full scale, so a 16-bit file stuck at its limit counts.
            if top >= 0.99995 { clipped += now.reduce(0) { $0 + (abs($1) >= 0.99995 ? 1 : 0) } }
            let run = tails[side] + now
            var out = [Float](repeating: 0, count: n)
            for filter in between {
                vDSP_conv(run, 1, filter, 1, &out, 1, vDSP_Length(n), 12)
                peak = max(peak, vDSP.maximumMagnitude(out))
            }
            tails[side] = Array(run.suffix(11))
            waiting[side] += now
        }
        var at = 0
        while waiting[0].count - at >= Self.size { transform(at); at += Self.hop }
        if at > 0 { for side in 0..<2 { waiting[side].removeFirst(at) } }
    }

    private mutating func transform(_ at: Int) {
        let half = Self.size / 2
        var real = [[Float]](repeating: [Float](repeating: 0, count: half), count: 2), imag = real
        for side in 0..<2 {
            let frame = vDSP.multiply(waiting[side][at..<at + Self.size], window)
            real[side].withUnsafeMutableBufferPointer { re in imag[side].withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                frame.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half)) }
                fft.forward(input: split, output: &split)
                im[0] = 0 // the top frequency is packed in here; it is above hearing
            } }
        }
        func add(_ a: Int, _ b: Int, _ sum: inout [Double]) {
            let power = vDSP.add(multiplication: (real[a], real[b]), multiplication: (imag[a], imag[b]))
            sum = vDSP.add(sum, vDSP.floatToDouble(power))
        }
        add(0, 0, &ll); add(1, 1, &rr); add(0, 1, &lr)
        frames += 1
    }

    func finish(_ hops: [Hop]) -> Mix {
        var mix = Mix()
        mix.clipped = clipped
        mix.loudness = integratedLoudness(hops)
        if peak > 0 { mix.truePeak = 20 * log10(Double(peak)) }
        // Loudness of every 3 seconds, ten times a second.
        var sums = [0.0]
        for hop in hops { sums.append(sums.last! + hop.energy) }
        let short = stride(from: 120, through: hops.count, by: 4).map { (sums[$0] - sums[$0 - 120]) / 120 }
        if let loudest = short.max(), loudness(loudest) > -70, let top = mix.truePeak { mix.punch = top - loudness(loudest) }
        let heard = short.filter { loudness($0) > -70 }
        if !heard.isEmpty {
            let gate = loudness(heard.reduce(0, +) / Double(heard.count)) - 20
            let kept = heard.map(loudness).filter { $0 > gate }.sorted()
            func at(_ part: Double) -> Double { kept[Int((Double(kept.count - 1) * part).rounded())] }
            if !kept.isEmpty { mix.range = at(0.95) - at(0.1) }
        }
        if let whole = mix.loudness, let mono = gatedLoudness(soundingBlocks(hops, mono: true)) { mix.monoLoss = whole - mono }
        let middle = sumLL + sumRR + 2 * sumLR, sides = sumLL + sumRR - 2 * sumLR
        if middle > 0, sides > middle * 1e-6 { mix.width = 10 * log10(sides / middle) }
        if sumLL > 0, sumRR > 0 { mix.correlation = sumLR / (sumLL * sumRR).squareRoot() }

        guard frames > 0 else { return mix }
        let step = rate / Double(Self.size)
        /// Adds up the power between two frequencies, sharing out the ones on an edge.
        func fold(_ power: [Double], _ hz: ClosedRange<Double>) -> Double {
            var sum = 0.0
            for i in max(1, Int(hz.lowerBound / step))...min(power.count - 1, Int(hz.upperBound / step) + 1) {
                let low = (Double(i) - 0.5) * step, high = low + step
                sum += power[i] * max(0, min(high, hz.upperBound) - max(low, hz.lowerBound)) / step
            }
            return sum
        }
        let low = 20.0...120.0, a = fold(ll, low), b = fold(rr, low)
        if a > 0, b > 0 { mix.lowEnd = max(-1, min(1, fold(lr, low) / (a * b).squareRoot())) }
        mix.widths = Band.allCases.map { band in
            let both = fold(ll, band.hz) + fold(rr, band.hz), shared = 2 * fold(lr, band.hz)
            guard both > 0 else { return nil }
            return max(monoFloor, min(-monoFloor, 10 * log10(max(1e-9, both - shared) / max(1e-9, both + shared))))
        }
        guard let whole = mix.loudness else { return mix }
        // vDSP doubles its result, and a Hann window keeps 3/8 of the power.
        let scale = 2 / (Double(Self.size) * Double(Self.size) * 0.375) / 4 / Double(frames)
        for band in Band.allCases {
            let hz = band.hz.lowerBound...min(band.hz.upperBound, rate / 2)
            let power = (fold(ll, hz) + fold(rr, hz)) / 2 * scale / log2(hz.upperBound / hz.lowerBound)
            if power > 0 { mix.bands[band.rawValue] = 10 * log10(power) - whole }
        }
        let half = exp2(1.0 / 12)
        mix.tone = toneHz.map { hz in
            guard hz * half < rate / 2 else { return nil }
            let power = (fold(ll, hz / half...hz * half) + fold(rr, hz / half...hz * half)) / 2 * scale * 6
            return power > 0 ? 10 * log10(power) - whole : nil
        }
        return mix
    }
}

/// Something about a song that stands out from the rest of the list, or that is wrong by itself.
public struct MixNote: Equatable, Sendable {
    public enum About: Hashable, Sendable { case loudness, truePeak, clipping, punch, range, band(Band), width, phase, lowEnd, mono }
    public let about: About
    /// Far out, not just a little.
    public let serious: Bool
    public let text: String
}

/// The middle value of every reading, which one odd song can't drag around.
public func middleMix(_ all: [Mix]) -> Mix {
    func middle(_ pick: (Mix) -> Double?) -> Double? {
        let v = all.compactMap(pick).sorted(), n = v.count
        return n == 0 ? nil : n % 2 == 1 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2
    }
    var mix = Mix()
    mix.loudness = middle(\.loudness); mix.truePeak = middle(\.truePeak); mix.punch = middle(\.punch)
    mix.range = middle(\.range); mix.width = middle(\.width)
    mix.bands = Band.allCases.map { band in middle { $0.bands[band.rawValue] } }
    mix.widths = Band.allCases.map { band in middle { $0.widths[band.rawValue] } }
    mix.tone = toneHz.indices.map { i in middle { $0.tone[i] } }
    return mix
}

/// A tone curve without its smallest wiggles.
public func smooth(_ tone: [Double?]) -> [Double?] {
    tone.indices.map { i in
        guard let v = tone[i] else { return nil }
        let a = i > 0 ? tone[i - 1] ?? v : v, b = i < tone.count - 1 ? tone[i + 1] ?? v : v
        return (a + 2 * v + b) / 4
    }
}

/// Where most of the songs sit at each point of `toneHz`: at least 3 dB either side of the middle song, and more where the songs differ more.
public func toneRange(_ all: [Mix]) -> [ClosedRange<Double>?] {
    let curves = all.map { smooth($0.tone) }
    return toneHz.indices.map { i in
        let v = curves.compactMap { $0[i] }.sorted()
        guard !v.isEmpty else { return nil }
        func at(_ part: Double) -> Double {
            let x = part * Double(v.count - 1), low = Int(x)
            return v[low] + (x - Double(low)) * (v[min(low + 1, v.count - 1)] - v[low])
        }
        return min(at(0.5) - 3, at(0.2))...max(at(0.5) + 3, at(0.8))
    }
}

/// A stretch of frequencies where a song is outside the album's range.
public struct ToneSpan: Equatable, Sendable {
    public let hz: ClosedRange<Double>
    /// How far outside at its worst, in dB. Below zero when it is too quiet.
    public let over: Double
}

/// The stretches where a song is too hot or too quiet, worst first. Less than 1 dB outside is left out.
public func toneSpans(_ tone: [Double?], outside range: [ClosedRange<Double>?]) -> [ToneSpan] {
    let half = exp2(1.0 / 12)
    let over = zip(smooth(tone), range).map { value, range -> Double in
        guard let value, let range else { return 0 }
        return value > range.upperBound ? value - range.upperBound : min(0, value - range.lowerBound)
    }
    var spans: [ToneSpan] = [], i = 0
    while i < over.count {
        guard over[i] != 0 else { i += 1; continue }
        var end = i
        while end + 1 < over.count, over[end + 1] * over[i] > 0 { end += 1 }
        let worst = over[i...end].max { abs($0) < abs($1) }!
        if abs(worst) >= 1 { spans.append(ToneSpan(hz: toneHz[i] / half...min(20000, toneHz[end] * half), over: worst)) }
        i = end + 1
    }
    return spans.sorted { abs($0.over) > abs($1.over) }
}

/// MasterLab's checks, with its limits (core/src/flags.rs there).
public func mixNotes(_ mix: Mix, against rest: Mix) -> [MixNote] {
    var notes: [MixNote] = []
    func f(_ v: Double) -> String { String(format: "%.1f", abs(v)) }
    func check(_ about: MixNote.About, _ over: Double, _ limits: (Double, Double), _ text: @autoclosure () -> String) {
        if over > limits.0 { notes.append(MixNote(about: about, serious: over > limits.1, text: text())) }
    }
    if let a = mix.loudness, let b = rest.loudness {
        let d = a - b, by = String(format: "%.1f", (abs(d) * 2).rounded() / 2)
        check(.loudness, abs(d), (1, 2), d > 0 ? "\(f(d)) LU louder than the rest. Pull it down about \(by) dB." : "\(f(d)) LU quieter than the rest. Bring it up about \(by) dB.")
    }
    if let a = mix.truePeak {
        check(.truePeak, a, (-1, 0), "Peaks reach \(String(format: "%.1f", a)) dBTP, so it may clip once it is made into an MP3 or streamed.")
    }
    if mix.clipped > 0 { check(.clipping, Double(mix.clipped), (0, 10), "\(mix.clipped) clipped \(mix.clipped == 1 ? "sample" : "samples").") }
    if let a = mix.punch, let b = rest.punch {
        check(.punch, b - a, (2, 4), "\(f(b - a)) dB more squashed than the rest. Ease off the limiter or bus compressor.")
    }
    if let a = mix.range, let b = rest.range {
        check(.range, abs(a - b), (3, 5), a > b ? "Loud and quiet parts are \(f(a - b)) LU further apart than in the rest." : "Loud and quiet parts are \(f(a - b)) LU closer together than in the rest, so it may sound flatter.")
    }
    for band in Band.allCases {
        guard let a = mix.bands[band.rawValue], let b = rest.bands[band.rawValue] else { continue }
        check(.band(band), abs(a - b), (2, 3.5), "\(band.name) is \(f(a - b)) dB \(a > b ? "hotter" : "lower") than the rest. \(hint(band, hot: a > b))")
    }
    if let a = mix.width, let b = rest.width {
        check(.width, abs(a - b), (2, 4), a > b ? "\(f(a - b)) dB wider than the rest. Check wideners, doubled parts and wide reverbs." : "\(f(a - b)) dB narrower than the rest. Check for parts that were made mono.")
    }
    if let a = mix.correlation { check(.phase, -a, (-0.2, 0), "Left and right have little in common, so it may lose body in mono.") }
    if let a = mix.lowEnd {
        check(.lowEnd, -a, (-0.5, 0), a < 0 ? "Below 120 Hz left and right are out of phase. The bass may vanish in mono and cut badly on vinyl." : "Below 120 Hz left and right only partly agree. Keep the low end closer to the center, above all for vinyl.")
    }
    if let a = mix.monoLoss { check(.mono, a, (1.5, 3), "Loses \(f(a)) LU in mono. Wide parts may vanish on phones.") }
    return notes.filter(\.serious) + notes.filter { !$0.serious }
}

/// Where to look when a tone range is off.
public func hint(_ band: Band, hot: Bool) -> String {
    switch band {
    case .sub: return hot ? "Check the 808 and sub bass level." : "Check for a high-pass filter cutting the sub, or a quiet 808."
    case .bass: return hot ? "Check the kick and bass level." : "Check that the kick and bass aren't being cut or masked."
    case .lowMid: return hot ? "Check for mud around 300 Hz." : "It may sound thin around 300 Hz."
    case .mid: return hot ? "Check for boxy sounds around 1 kHz." : "Check that vocals and snares have enough body."
    case .highMid: return hot ? "Check for harsh vocals, snares or synths around 3 to 4 kHz." : "Check that vocals and snares still cut through."
    case .high: return hot ? "Check the hats, cymbals and any brightening." : "It may sound dull. Check the hats and air."
    }
}

/// Where a reading should be, and what to do when it isn't there.
public struct Goal: Equatable, Sendable {
    public let good: String
    public let note: MixNote?
    public let fix: String?
}

/// Uses the same limits as `mixNotes`. Nil when there is nothing to compare the reading with.
public func goal(_ about: MixNote.About, _ mix: Mix, against rest: Mix?) -> Goal? {
    let rest = rest ?? Mix()
    func f(_ v: Double) -> String { String(format: "%.1f", abs(v) < 0.05 ? 0 : v) }
    let good: String?, step: String?
    switch about {
    case .loudness:
        good = rest.loudness.map { "\(f($0 - 1)) to \(f($0 + 1)) LUFS, within 1 LU of the middle of your list." }; step = nil
    case .truePeak, .clipping:
        good = "-1.0 dBTP or lower."; step = "Set the limiter's ceiling to -1 dBTP and bounce the song again."
    case .punch:
        good = rest.punch.map { "\(f($0 - 2)) dB or more, so it isn't much more squashed than the middle of your list." }; step = nil
    case .range:
        good = rest.range.map { "\(f(max(0, $0 - 3))) to \(f($0 + 3)) LU, within 3 LU of the middle of your list." }
        step = (mix.range ?? 0) > (rest.range ?? 0) ? "Bring up the quiet parts or hold back the loud ones, unless the contrast is meant."
            : "Ease off the compression, or let the quiet parts drop."
    case .band(let band):
        good = rest.bands[band.rawValue].map { _ in "-2.0 to +2.0 dB." }; step = nil
    case .width:
        good = rest.width.map { "\(f($0 - 2)) to \(f($0 + 2)) dB, within 2 dB of the middle of your list." }; step = nil
    case .phase:
        good = "0.2 or higher."; step = "Check wideners and stereo effects, and listen in mono."
    case .lowEnd:
        good = "0.5 or higher."; step = "Make the bass and kick mono below 120 Hz."
    case .mono:
        good = "1.5 LU or less."; step = "Narrow the widest parts, and listen in mono."
    }
    guard let good else { return nil }
    let note = mixNotes(mix, against: rest).first { $0.about == about }
    return Goal(good: good, note: note, fix: note.map { [$0.text, step].compactMap { $0 }.joined(separator: " ") })
}
