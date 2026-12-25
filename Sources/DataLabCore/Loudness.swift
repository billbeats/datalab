import AVFoundation

/// Lowest value the meters report; stands in for silence.
public let silenceFloor: Double = -120

func loudness(_ energy: Double) -> Double {
    energy > 1e-12 ? -0.691 + 10 * log10(energy) : silenceFloor
}

struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var z1 = 0.0, z2 = 0.0

    @inline(__always) mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    /// ITU-R BS.1770 stage 1 (high shelf), derived for any sample rate.
    static func shelf(_ rate: Double) -> Biquad {
        let k = tan(.pi * 1681.974450955533 / rate), q = 0.7071752369554196
        let vh = pow(10, 3.999843853973347 / 20), vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        return Biquad(b0: (vh + vb * k / q + k * k) / a0, b1: 2 * (k * k - vh) / a0,
                      b2: (vh - vb * k / q + k * k) / a0,
                      a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }

    /// ITU-R BS.1770 stage 2 (high pass).
    static func highPass(_ rate: Double) -> Biquad {
        let k = tan(.pi * 38.13547087602444 / rate), q = 0.5003270373238773
        let a0 = 1 + k / q + k * k
        return Biquad(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }
}

/// One 25 ms slice of measured stereo audio.
public struct Hop {
    public var peakL: Float = 0, peakR: Float = 0
    /// K-weighted mean square, left plus right.
    public var energy: Double = 0
    /// The same for the song played in mono.
    var mono: Double = 0
}

/// Splits stereo audio into 25 ms hops with peaks and K-weighted energy.
public struct HopMeter {
    public static let hopsPerSecond = 40
    public let hopFrames: Int
    private var shelfL, shelfR, highL, highR: Biquad
    private var current = Hop()
    private var filled = 0

    public init(sampleRate: Double) {
        hopFrames = Int((sampleRate / Double(Self.hopsPerSecond)).rounded())
        shelfL = .shelf(sampleRate); shelfR = shelfL
        highL = .highPass(sampleRate); highR = highL
    }

    public mutating func process(_ buffer: AVAudioPCMBuffer, _ emit: (Hop) -> Void) {
        let left = buffer.floatChannelData![0], right = buffer.floatChannelData![1]
        for i in 0..<Int(buffer.frameLength) {
            current.peakL = max(current.peakL, abs(left[i]))
            current.peakR = max(current.peakR, abs(right[i]))
            let l = highL.process(shelfL.process(Double(left[i])))
            let r = highR.process(shelfR.process(Double(right[i])))
            current.energy += l * l + r * r
            current.mono += (l + r) * (l + r) / 2
            filled += 1
            if filled == hopFrames {
                current.energy /= Double(hopFrames)
                current.mono /= Double(hopFrames)
                emit(current)
                current = Hop()
                filled = 0
            }
        }
    }
}

public func windowLoudness(_ hops: ArraySlice<Hop>) -> Double {
    hops.isEmpty ? silenceFloor : loudness(hops.reduce(0) { $0 + $1.energy } / Double(hops.count))
}

/// The energy of every 400 ms block, ten a second, leaving out silence (under -70 LUFS).
func soundingBlocks(_ hops: [Hop], mono: Bool = false) -> [Double] {
    guard hops.count >= 16 else { return [] }
    return stride(from: 0, through: hops.count - 16, by: 4).compactMap { start in
        let mean = hops[start..<start + 16].reduce(0) { $0 + (mono ? $1.mono : $1.energy) } / 16
        return loudness(mean) > -70 ? mean : nil
    }
}

/// The loudness of a set of blocks, leaving out those 10 LU under the rest. Given the blocks of several songs, it is
/// the loudness of all of them played as one.
public func gatedLoudness(_ blocks: [Double]) -> Double? {
    guard !blocks.isEmpty else { return nil }
    let gate = loudness(blocks.reduce(0, +) / Double(blocks.count)) - 10
    let kept = blocks.filter { loudness($0) > gate }
    return kept.isEmpty ? nil : loudness(kept.reduce(0, +) / Double(kept.count))
}

public func integratedLoudness(_ hops: [Hop]) -> Double? { gatedLoudness(soundingBlocks(hops)) }

/// What was measured in a song, or in the part of it between the trim handles.
public struct Reading: Sendable {
    /// nil when it is silent or shorter than 0.4 s.
    public let integrated: Double?
    public let peakDB: Double
    public let mix: Mix
    /// For the loudness of the whole album.
    public let blocks: [Double]

    init(_ hops: [Hop], _ meter: MixMeter) {
        let peak = hops.reduce(Float(0)) { max($0, $1.peakL, $1.peakR) }
        peakDB = peak > 0 ? 20 * log10(Double(peak)) : silenceFloor
        blocks = soundingBlocks(hops)
        integrated = gatedLoudness(blocks)
        mix = meter.finish(hops)
    }
}

public struct SongAnalysis: Sendable {
    public let duration: Double
    /// Loudness every 0.1 s, for drawing.
    public let shape: [Double]
    /// The same, averaged over the 3.5 seconds around each point, for the heat colors.
    public let around: [Double]
    public let whole: Reading
    /// The reading between the trim handles, when the song is trimmed.
    public var trimmed: Reading?

    public var reading: Reading { trimmed ?? whole }
    public var integrated: Double? { reading.integrated }
    public var peakDB: Double { reading.peakDB }
    public var mix: Mix { reading.mix }
}

private func scan(_ url: URL, _ part: ClosedRange<Double>? = nil) throws -> (hops: [Hop], meter: MixMeter, seconds: Double) {
    let reader = try SongReader(url: url, startAt: part?.lowerBound ?? 0), rate = reader.format.sampleRate
    var meter = HopMeter(sampleRate: rate), mix = MixMeter(sampleRate: rate), hops: [Hop] = []
    var left = part.map { Int(($0.upperBound - $0.lowerBound) * rate) } ?? .max, frames = 0
    while left > 0, let buffer = try reader.read(frames: AVAudioFrameCount(min(4096, left))) {
        try Task.checkCancellation()
        frames += Int(buffer.frameLength); left -= Int(buffer.frameLength)
        meter.process(buffer) { hops.append($0) }
        mix.process(buffer)
    }
    guard frames > 0 else { throw CocoaError(.fileReadCorruptFile) }
    return (hops, mix, Double(frames) / rate)
}

public func analyze(_ url: URL) throws -> SongAnalysis {
    let (hops, mix, seconds) = try scan(url)
    let shape = stride(from: 0, to: hops.count, by: 4).map { windowLoudness(hops[$0..<min($0 + 4, hops.count)]) }
    let around = shape.indices.map { i in
        let near = shape[max(0, i - 17)...min(shape.count - 1, i + 17)]
        return 10 * log10(near.reduce(0) { $0 + pow(10, $1 / 10) } / Double(near.count))
    }
    return SongAnalysis(duration: seconds, shape: shape, around: around, whole: Reading(hops, mix))
}

/// Measures only part of a song, given in seconds.
public func measurePart(_ url: URL, _ part: ClosedRange<Double>) throws -> Reading {
    let (hops, mix, _) = try scan(url, part)
    return Reading(hops, mix)
}
