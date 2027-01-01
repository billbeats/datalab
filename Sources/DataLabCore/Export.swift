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
        self == .encoder ? "The MP3 encoder could not start." : "That is too long for one WAV file."
    }
}

/// Does several pieces of an export side by side, on up to half the Mac's cores. Gives back how each went,
/// with nil for the ones never started because the export was stopped. `done` hears how many are over after each one.
public func sideBySide<T: Sendable>(_ work: [@Sendable () throws -> T], done: @escaping @Sendable (Int) -> Void = { _ in }) async -> [Result<T, Error>?] {
    await withTaskGroup(of: (Int, Result<T, Error>).self) { group in
        var results = [Result<T, Error>?](repeating: nil, count: work.count), next = 0, over = 0
        func start() {
            guard next < work.count, !Task.isCancelled else { return }
            let i = next
            next += 1
            group.addTask(priority: .userInitiated) { (i, Result { try work[i]() }) }
        }
        for _ in 0..<max(2, ProcessInfo.processInfo.activeProcessorCount / 2) { start() }
        for await (i, result) in group {
            results[i] = result
            over += 1
            done(over)
            start()
        }
        return results
    }
}

/// A file name nothing has yet in `place`, with a number added when the plain one is taken.
public func freeName(_ name: String, _ ending: String, in place: URL) -> URL {
    for n in 1... {
        let url = place.appendingPathComponent((n == 1 ? name : "\(name) \(n)") + "." + ending)
        if !FileManager.default.fileExists(atPath: url.path) { return url }
    }
    fatalError()
}

/// Makes a new folder for an export, adding a number rather than reusing one that is there.
public func makeExportFolder(_ name: String, in place: URL) throws -> URL {
    for n in 1... {
        let url = place.appendingPathComponent(n == 1 ? name : "\(name) \(n)")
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
        let run = try JoinedReader([source], kind)
        if kind == .mp3 { try writeMP3(run, out, progress) } else { try writeWAV(run, kind, out, progress) }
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

/// One song on a side, for `exportSide` and the track list.
public struct SideSong: Sendable {
    public let url: URL, title: String
    public init(url: URL, title: String) { self.url = url; self.title = title }
}

public struct SideError: LocalizedError {
    public let title: String, reason: Error
    public var errorDescription: String? { "\(title): \(reason.localizedDescription)" }
}

/// A finished side: where each song starts in the file and how long the file is, in seconds.
public struct SideResult: Sendable {
    public let starts: [Double], length: Double
    /// False when the album's info could not be written into the file.
    public let tagged: Bool
    public init(starts: [Double], length: Double, tagged: Bool) { self.starts = starts; self.length = length; self.tagged = tagged }
}

/// Joins songs into one file in `target`, which must not exist, with nothing added or left out between them and no change in level.
/// Uses the highest sample rate among the songs. A failed or cancelled export leaves nothing behind.
public func exportSide(_ songs: [SideSong], as kind: ExportKind, to target: URL, tag: ID3Tag, progress: (Double) -> Void = { _ in }) throws -> SideResult {
    try Data().write(to: target, options: .withoutOverwriting)
    var run: JoinedReader?
    do {
        let joined = try JoinedReader(songs.map(\.url), kind)
        run = joined
        let out = try FileHandle(forWritingTo: target)
        defer { try? out.close() }
        if kind == .mp3 { try writeMP3(joined, out, progress) } else { try writeWAV(joined, kind, out, progress) }
        try out.close()
        var tagged = true
        do { try SongInfo.write(tag, to: target) } catch { tagged = false }
        return SideResult(starts: joined.starts.map { Double($0) / joined.rate }, length: Double(joined.frames) / joined.rate, tagged: tagged)
    } catch {
        // Only ever removes the unfinished file made here.
        try? FileManager.default.removeItem(at: target)
        if let run, run.readFailed { throw SideError(title: songs[run.index].title, reason: error) }
        throw error
    }
}

/// The start time of every song on each side, as plain text.
public func trackList(album: String, artist: String, sides: [(name: String, file: String, songs: [SideSong], result: SideResult)]) -> String {
    func time(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
    var lines = [album, artist].filter { !$0.isEmpty }
    for side in sides {
        if !lines.isEmpty { lines.append("") }
        lines += ["SIDE \(side.name)", "File: \(side.file)", "Total: \(time(side.result.length))", "", "     Start   Length  Song"]
        for (i, song) in side.songs.enumerated() {
            let start = side.result.starts[i], end = i + 1 < side.songs.count ? side.result.starts[i + 1] : side.result.length
            lines.append("\(side.name)\(i + 1)".padding(toLength: 5, withPad: " ", startingAt: 0) + time(start) + "   " + time(end - start) + "   " + song.title)
        }
    }
    return lines.joined(separator: "\n") + "\n"
}

/// Start times for all the songs in one file, written the way YouTube reads chapters from a video's description: "0:48 Tomorrow".
public func chapterList(album: String, artist: String, file: String, songs: [SideSong], result: SideResult) -> String {
    let names = [album, artist].filter { !$0.isEmpty }
    return (names + (names.isEmpty ? [] : [""]) + ["File: \(file)", "Total: \(chapterTime(result.length))", ""] + chapterLines(songs, result)).joined(separator: "\n") + "\n"
}
func chapterLines(_ songs: [SideSong], _ result: SideResult) -> [String] { zip(songs, result.starts).map { "\(chapterTime($1)) \($0.title)" } }
/// Rounded down, so a chapter never starts after its song does.
private func chapterTime(_ seconds: Double) -> String {
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
/// Up to six songs under half an hour is an EP, as the streaming stores count it. A single song is neither.
func recordKind(songs: Int, length: Double) -> String { songs < 2 ? "" : songs <= 6 && length < 1800 ? "Full EP" : "Full Album" }

/// Reads songs one after another as a single stream at one sample rate.
final class JoinedReader {
    let rate: Double
    /// The frame where each song read so far starts.
    private(set) var starts: [Int] = []
    private(set) var frames = 0
    private(set) var index = 0
    /// The last error came from reading the song at `index`.
    private(set) var readFailed = false
    /// The current song is already 16-bit at this rate.
    private(set) var exact = false
    private let urls: [URL]
    private var expected = 0.0
    private var reader: SongReader?

    init(_ urls: [URL], _ kind: ExportKind, rate fixed: Double? = nil) throws {
        self.urls = urls
        let files = urls.map { try? AVAudioFile(forReading: $0) }
        let native = files.compactMap { $0?.fileFormat.sampleRate }.max() ?? 44100
        switch kind {
        case _ where fixed != nil: rate = fixed!
        case .cd: rate = 44100
        case .wav24: rate = native
        // MP3 at 320 kbps exists at 32, 44.1 and 48 kHz only.
        case .mp3: rate = [32000, 44100, 48000].contains(native) ? native
            : (native.truncatingRemainder(dividingBy: 48000) == 0 ? 48000 : 44100)
        }
        for file in files.compactMap({ $0 }) { expected += Double(file.length) * rate / file.fileFormat.sampleRate }
    }

    var progress: Double { min(1, Double(frames) / max(1, expected)) }

    func read() throws -> AVAudioPCMBuffer? {
        do {
            while index < urls.count {
                if reader == nil {
                    let format = try AVAudioFile(forReading: urls[index]).fileFormat, native = format.settings
                    exact = (native[AVFormatIDKey] as? UInt32) == kAudioFormatLinearPCM && (native[AVLinearPCMBitDepthKey] as? Int) == 16
                        && format.sampleRate == rate
                    reader = try SongReader(url: urls[index], sampleRate: rate)
                    starts.append(frames)
                }
                if let buffer = try reader!.read(frames: 16384) {
                    frames += Int(buffer.frameLength)
                    return buffer
                }
                guard frames > starts[index] else { throw CocoaError(.fileReadCorruptFile) }
                reader = nil
                index += 1
            }
            return nil
        } catch {
            readFailed = true
            throw error
        }
    }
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

/// Random numbers for dither (SplitMix64). The system's own are made for secrets: slow, and several files at once wait for each other.
private struct Noise {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

private func writeWAV(_ run: JoinedReader, _ kind: ExportKind, _ out: FileHandle, _ progress: (Double) -> Void) throws {
    let rate = run.rate, bits = kind == .cd ? 16 : 24, frame = 2 * bits / 8

    func header(_ size: Int) -> Data {
        var d = Data("RIFF".utf8)
        func put(_ n: Int, _ count: Int) { for i in 0..<count { d.append(UInt8(n >> (8 * i) & 255)) } }
        put(36 + size, 4); d += Data("WAVEfmt ".utf8); put(16, 4); put(1, 2); put(2, 2)
        put(Int(rate), 4); put(Int(rate) * frame, 4); put(frame, 2); put(bits, 2)
        d += Data("data".utf8); put(size, 4)
        return d
    }
    try out.write(contentsOf: header(0))
    var frames = 0, random = Noise(state: .random(in: 0...UInt64.max))
    let scale = Float(1 << (bits - 1))
    while let buffer = try run.read() {
        try Task.checkCancellation()
        // Dither when bits are being dropped; a 16-bit 44.1 kHz source passes through exactly.
        let dither = kind == .cd && !run.exact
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
        progress(run.progress)
    }
    guard frames > 0 else { throw CocoaError(.fileReadCorruptFile) }
    try out.seek(toOffset: 0)
    try out.write(contentsOf: header(frames * frame))
}

private func writeMP3(_ run: JoinedReader, _ out: FileHandle, _ progress: (Double) -> Void) throws {
    let rate = run.rate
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
    while let buffer = try run.read() {
        try Task.checkCancellation()
        let n = buffer.frameLength, channels = buffer.floatChannelData!
        let made = lame_encode_buffer_ieee_float(lame, channels[0], channels[1], Int32(n), &bytes, Int32(bytes.count))
        guard made >= 0 else { throw ExportError.encoder }
        try out.write(contentsOf: bytes[..<Int(made)])
        frames += Int(n)
        progress(run.progress)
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
