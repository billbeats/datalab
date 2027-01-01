import AppKit
import AVFoundation

private func picture(_ data: Data?) -> CGImage? {
    data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
}

/// Makes a tall or square MP4 of one part of a song. The file may not exist yet, and a failed or cancelled export leaves nothing behind.
public func exportTeaser(_ url: URL, part: TeaserPart, look: TeaserLook, shape: VideoShape = .tall, words: TeaserWords, cover: Data?, to target: URL, progress: (Double) -> Void = { _ in }) throws {
    guard !FileManager.default.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
    let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Making a video")
    defer { ProcessInfo.processInfo.endActivity(awake) }
    let cut = FileManager.default.temporaryDirectory.appendingPathComponent("DataLab \(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: cut) }
    try cutPart(url, part, to: cut)
    let song = SideSong(url: cut, title: words.title), sound = try VideoSound([song]) { _ in }
    do { try write([song], TeaserPicture(look, shape: shape, sound: sound, words: words, cover: picture(cover)), to: target, marked: false, progress) }
    catch { try? FileManager.default.removeItem(at: target); throw error }
}

/// The part as its own file at the video's rate, with short fades so it doesn't click. The level stays as it is.
func cutPart(_ url: URL, _ part: TeaserPart, to target: URL) throws {
    let rate = VideoSound.rate, reader = try SongReader(url: url, sampleRate: rate, startAt: part.start), total = Int(part.length * rate)
    let file = try AVAudioFile(forWriting: target, settings: reader.format.settings)
    let rise = part.start > 0 ? 0.02 * rate : 0, fall = min(0.7, part.length / 4) * rate
    var done = 0
    while done < total, let buffer = try reader.read() {
        try Task.checkCancellation()
        buffer.frameLength = min(buffer.frameLength, AVAudioFrameCount(total - done))
        for i in 0..<Int(buffer.frameLength) {
            let at = Double(done + i), gain = Float(min(1, rise > 0 ? at / rise : 1, (Double(total) - at) / fall))
            guard gain < 1 else { continue }
            for c in 0..<2 { buffer.floatChannelData![c][i] *= gain }
        }
        try file.write(from: buffer)
        done += Int(buffer.frameLength)
    }
    guard done > 0 else { throw CocoaError(.fileReadCorruptFile) }
}

/// Small frames of a teaser before it is made.
public final class TeaserPreview: Sendable {
    private let picture: TeaserPicture
    public let part: TeaserPart
    public init(_ map: SongMap, part: TeaserPart, look: TeaserLook, shape: VideoShape = .tall, words: TeaserWords, cover: Data?) {
        self.part = part
        picture = TeaserPicture(look, shape: shape, sound: map.sound, words: words, cover: DataLabCore.picture(cover), from: part.start, length: part.length)
    }
    /// The frame `t` seconds into the part.
    public func frame(_ t: Double, width: Int) -> CGImage? {
        let c = canvas(width, width * picture.shape.size.height / 1080)
        c.scaleBy(x: Double(width) / 1080, y: Double(width) / 1080)
        picture.draw(max(0, min(part.length, t)), in: c)
        return c.makeImage()
    }
}
