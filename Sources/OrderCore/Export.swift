import AVFoundation
import CLame

public enum ExportKind: String, CaseIterable, Identifiable, Sendable {
    case cd = "CD WAV", mp3 = "MP3 320", wav24 = "WAV 24-bit"
    public var id: String { rawValue }
    public var fileExtension: String { self == .mp3 ? "mp3" : "wav" }
}

public enum ExportError: LocalizedError {
    case encoder, tooLong
    public var errorDescription: String? {
        self == .encoder ? "The MP3 encoder could not start." : "The song is too long for a WAV file."
    }
}

/// Makes a new folder for an export, adding a number rather than reusing one that is there.
public func makeExportFolder(_ kind: ExportKind, in place: URL) throws -> URL {
    for n in 1... {
        let url = place.appendingPathComponent(n == 1 ? kind.rawValue : "\(kind.rawValue) \(n)")
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        } catch CocoaError.fileWriteFileExists { continue }
    }
    fatalError("unreachable")
}

/// Converts one song into `target`, which must not exist, and carries its info over.
/// `fill` goes only into fields the source has empty.
/// Returns false when the info could not be carried over. A failed or cancelled export leaves nothing behind.
@discardableResult
public func exportSong(_ source: URL, as kind: ExportKind, to target: URL, title: String? = nil,
                       track: String? = nil, fill: [TagField: String] = [:], progress: (Double) -> Void = { _ in }) throws -> Bool {
    do {
        if kind == .mp3, source.pathExtension.lowercased() == "mp3" {
            // Encoding an MP3 again would only lose quality.
            try FileManager.default.copyItem(at: source, to: target)
            return setInfo(from: source, on: target, title: title, track: track, fill: fill)
        }
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: target)
        defer { try? out.close() }
        if kind == .mp3 { try writeMP3(source, out, progress) } else { try writeWAV(source, kind, out, progress) }
        try out.close()
    } catch {
        // Only ever removes the unfinished file made here.
        if (error as? CocoaError)?.code != .fileWriteFileExists { try? FileManager.default.removeItem(at: target) }
        throw error
    }
    return setInfo(from: source, on: target, title: title, track: track, fill: fill)
}

private func setInfo(from source: URL, on target: URL, title: String?, track: String?, fill: [TagField: String]) -> Bool {
    do {
        var tag = SongInfo.canEdit(source) ? try SongInfo.read(source) : ID3Tag()
        if let title { tag[.title] = title }
        if let track { tag[.track] = track }
        tag.fillEmpty(fill)
        if try !SongInfo.read(target).matches(tag) { try SongInfo.write(tag, to: target) }
        return true
    } catch { return false }
}

/// Saves the songs' artwork as picture files at its full size. One picture shared by the songs becomes "Cover";
/// different pictures are named after the first song that has each. Returns the files made.
public func exportCovers(_ songs: [(source: URL, name: String)], to folder: URL) throws -> [URL] {
    var covers: [(data: Data, name: String)] = []
    for song in songs where SongInfo.canEdit(song.source) {
        guard let cover = try? SongInfo.read(song.source).cover, !covers.contains(where: { $0.data == cover }) else { continue }
        covers.append((cover, song.name))
    }
    return try covers.map { cover in
        let type = cover.data.starts(with: [0x89, 0x50]) ? "png" : "jpg"
        let url = folder.appendingPathComponent((covers.count == 1 ? "Cover" : "Cover - " + cover.name) + "." + type)
        try cover.data.write(to: url, options: .withoutOverwriting)
        return url
    }
}

private func writeWAV(_ source: URL, _ kind: ExportKind, _ out: FileHandle, _ progress: (Double) -> Void) throws {
    let file = try AVAudioFile(forReading: source)
    let native = file.fileFormat.settings
    let rate = kind == .cd ? 44100 : file.fileFormat.sampleRate
    let bits = kind == .cd ? 16 : 24, frame = 2 * bits / 8
    // Dither when bits are being dropped; a 16-bit 44.1 kHz source passes through exactly.
    let exact = (native[AVFormatIDKey] as? UInt32) == kAudioFormatLinearPCM && (native[AVLinearPCMBitDepthKey] as? Int) == 16
        && file.fileFormat.sampleRate == rate
    let dither = kind == .cd && !exact
    let reader = try SongReader(url: source, sampleRate: rate)
    let total = max(1, Double(file.length) * rate / file.fileFormat.sampleRate)

    func header(_ size: Int) -> Data {
        var d = Data("RIFF".utf8)
        func put(_ n: Int, _ count: Int) { for i in 0..<count { d.append(UInt8(n >> (8 * i) & 255)) } }
        put(36 + size, 4); d += Data("WAVEfmt ".utf8); put(16, 4); put(1, 2); put(2, 2)
        put(Int(rate), 4); put(Int(rate) * frame, 4); put(frame, 2); put(bits, 2)
        d += Data("data".utf8); put(size, 4)
        return d
    }
    try out.write(contentsOf: header(0))
    var frames = 0, random = SystemRandomNumberGenerator()
    let scale = Float(1 << (bits - 1))
    while let buffer = try reader.read(frames: 16384) {
        try Task.checkCancellation()
        let n = Int(buffer.frameLength), channels = buffer.floatChannelData!
        var bytes = [UInt8]()
        bytes.reserveCapacity(n * frame)
        for i in 0..<n {
            for c in 0..<2 {
                var x = channels[c][i] * scale
                if dither {
                    let r = random.next()
                    x += (Float(UInt32(truncatingIfNeeded: r)) - Float(UInt32(truncatingIfNeeded: r >> 32))) / 4294967296
                }
                let v = Int32(max(-scale, min(scale - 1, x.rounded())))
                bytes.append(UInt8(truncatingIfNeeded: v))
                bytes.append(UInt8(truncatingIfNeeded: v >> 8))
                if bits == 24 { bytes.append(UInt8(truncatingIfNeeded: v >> 16)) }
            }
        }
        try out.write(contentsOf: bytes)
        frames += n
        guard frames * frame < (1 << 32) - 100 else { throw ExportError.tooLong }
        progress(min(1, Double(frames) / total))
    }
    guard frames > 0 else { throw CocoaError(.fileReadCorruptFile) }
    try out.seek(toOffset: 0)
    try out.write(contentsOf: header(frames * frame))
}

private func writeMP3(_ source: URL, _ out: FileHandle, _ progress: (Double) -> Void) throws {
    let file = try AVAudioFile(forReading: source)
    let native = file.fileFormat.sampleRate
    // MP3 at 320 kbps exists at 32, 44.1 and 48 kHz only.
    let rate = [32000, 44100, 48000].contains(native) ? native
        : (native.truncatingRemainder(dividingBy: 48000) == 0 ? 48000 : 44100)
    let reader = try SongReader(url: source, sampleRate: rate)
    let total = max(1, Double(file.length) * rate / native)
    guard let lame = lame_init() else { throw ExportError.encoder }
    defer { lame_close(lame) }
    lame_set_in_samplerate(lame, Int32(rate))
    lame_set_out_samplerate(lame, Int32(rate))
    lame_set_num_channels(lame, 2)
    lame_set_brate(lame, 320)
    lame_set_quality(lame, 2)
    lame_set_bWriteVbrTag(lame, 1)
    lame_set_write_id3tag_automatic(lame, 0)
    guard lame_init_params(lame) >= 0 else { throw ExportError.encoder }

    var frames = 0
    var bytes = [UInt8](repeating: 0, count: 65536)
    while let buffer = try reader.read(frames: 16384) {
        try Task.checkCancellation()
        let n = buffer.frameLength, channels = buffer.floatChannelData!
        let made = lame_encode_buffer_ieee_float(lame, channels[0], channels[1], Int32(n), &bytes, Int32(bytes.count))
        guard made >= 0 else { throw ExportError.encoder }
        try out.write(contentsOf: bytes[..<Int(made)])
        frames += Int(n)
        progress(min(1, Double(frames) / total))
    }
    guard frames > 0 else { throw CocoaError(.fileReadCorruptFile) }
    let last = lame_encode_flush(lame, &bytes, Int32(bytes.count))
    guard last >= 0 else { throw ExportError.encoder }
    try out.write(contentsOf: bytes[..<Int(last)])
    // The first frame holds the exact length, so players can join songs without a gap.
    let info = lame_get_lametag_frame(lame, &bytes, bytes.count)
    if info > 0, info <= bytes.count {
        try out.seek(toOffset: 0)
        try out.write(contentsOf: bytes[..<info])
    }
}
