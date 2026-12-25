import AVFoundation

/// Streams one audio file as stereo float buffers, converted to a chosen sample rate if needed.
/// Mono files are copied to both sides, which is how they are heard.
public final class SongReader {
    public let format: AVAudioFormat
    private let file: AVAudioFile
    private let converter: AVAudioConverter?
    private var sourceDone = false
    private var readError: Error?

    public init(url: URL, sampleRate: Double? = nil, startAt seconds: Double = 0) throws {
        file = try AVAudioFile(forReading: url)
        let native = file.processingFormat
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate ?? native.sampleRate, channels: 2)!
        if format.sampleRate != native.sampleRate {
            guard let stereo = AVAudioFormat(standardFormatWithSampleRate: native.sampleRate, channels: 2),
                  let made = AVAudioConverter(from: stereo, to: format) else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            made.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            converter = made
        } else {
            converter = nil
        }
        if seconds > 0 {
            file.framePosition = min(AVAudioFramePosition(seconds * native.sampleRate), file.length)
        }
    }

    /// The next stretch of audio, or nil at the end of the song.
    public func read(frames: AVAudioFrameCount = 4096) throws -> AVAudioPCMBuffer? {
        guard let converter else { return try readStereo(frames) }
        let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        var failure: NSError?
        converter.convert(to: out, error: &failure) { [self] _, status in
            do {
                if !sourceDone, let chunk = try readStereo(4096) {
                    status.pointee = .haveData
                    return chunk
                }
            } catch { readError = error }
            sourceDone = true
            status.pointee = .endOfStream
            return nil
        }
        if let error = readError ?? failure { throw error }
        return out.frameLength > 0 ? out : nil
    }

    private func readStereo(_ frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        guard file.framePosition < file.length else { return nil }
        let native = file.processingFormat
        let raw = AVAudioPCMBuffer(pcmFormat: native, frameCapacity: frames)!
        try file.read(into: raw, frameCount: frames)
        guard raw.frameLength > 0 else { return nil }
        if native.channelCount == 2 { return raw }
        let stereo = AVAudioFormat(standardFormatWithSampleRate: native.sampleRate, channels: 2)!
        let out = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: frames)!
        out.frameLength = raw.frameLength
        let bytes = Int(raw.frameLength) * MemoryLayout<Float>.size
        for side in 0..<2 {
            memcpy(out.floatChannelData![side], raw.floatChannelData![min(side, Int(native.channelCount) - 1)], bytes)
        }
        return out
    }
}
