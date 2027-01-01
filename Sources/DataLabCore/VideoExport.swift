import AppKit
import AVFoundation

public enum VideoError: LocalizedError {
    case start, picture, stuck
    public var errorDescription: String? { 
        switch self {
        case .start: "The video could not be made."
        case .picture: "The thumbnail picture could not be made."
        case .stuck: "The video stopped moving forward, so it was given up."
        }
    }
}

/// Makes one MP4 of all the songs back to back with moving pictures, and a chapter for each song. Neither file may exist yet.
/// The sound keeps its level. A failed or cancelled export leaves nothing behind.
public func exportVideo(_ songs: [SideSong], shape: VideoShape, album: String, artist: String, cover: Data?, to target: URL, thumbnail: URL?,
                        progress: (Double) -> Void = { _ in }) throws -> SideResult {
    for url in [target, thumbnail].compactMap({ $0 }) where FileManager.default.fileExists(atPath: url.path) { throw CocoaError(.fileWriteFileExists) }
    let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Making a video")
    defer { ProcessInfo.processInfo.endActivity(awake) }
    let sound = try VideoSound(songs) { progress($0 * 0.06) }
    let art = cover.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    let picture = VideoPicture(shape: shape, sound: sound, titles: songs.map(\.title), details: songs.map { details($0.url) }, album: album, artist: artist, cover: art)
    do {
        try write(songs, picture, to: target) { progress(0.06 + $0 * 0.94) }
        if let thumbnail {
            guard let data = NSBitmapImageRep(cgImage: picture.thumbnail()).representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { throw VideoError.picture }
            try data.write(to: thumbnail, options: .withoutOverwriting)
        }
    } catch {
        // Only ever removes the unfinished files made here.
        for url in [target, thumbnail].compactMap({ $0 }) { try? FileManager.default.removeItem(at: url) }
        throw error
    }
    return SideResult(starts: sound.starts, length: sound.length, tagged: true)
}

/// `marked` adds a chapter for each song.
func write(_ songs: [SideSong], _ picture: any MovingPicture, to target: URL, marked: Bool = true, _ progress: (Double) -> Void) throws {
    let (w, h) = picture.shape.size, sound = picture.sound, fps = VideoSound.fps
    let writer = try AVAssetWriter(outputURL: target, fileType: .mp4)
    // Not optimized for network use: that leaves a second full-size copy beside the video.
    // YouTube's advice for 1080p: H.264 High at about 8 Mbps, with 48 kHz AAC.
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoMaxKeyFrameIntervalKey: fps * 2, AVVideoExpectedSourceFrameRateKey: fps],
    ])
    let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: VideoSound.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 320_000])
    let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    let format = try chapterFormat(), chapters = AVAssetWriterInput(mediaType: .text, outputSettings: nil, sourceFormatHint: format)
    chapters.marksOutputTrackAsEnabled = false
    for input in marked ? [video, audio, chapters] : [video, audio] {
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw VideoError.start }
        writer.add(input)
    }
    if marked { video.addTrackAssociation(withTrackOf: chapters, type: AVAssetTrack.AssociationType.chapterList.rawValue) }
    guard writer.startWriting() else { throw writer.error ?? VideoError.start }
    defer { if writer.status == .writing { writer.cancelWriting() } }
    writer.startSession(atSourceTime: .zero)

    let run = try JoinedReader(songs.map(\.url), .wav24, rate: VideoSound.rate), batch = min(12, max(4, ProcessInfo.processInfo.activeProcessorCount))
    var next = 0, ready: [CVPixelBuffer] = [], heard = 0, soundDone = false, named = marked ? 0 : songs.count, lastMove = Date()
    var ahead: (buffers: [CVPixelBuffer], done: DispatchGroup)?
    defer { ahead?.done.wait() }
    /// Starts drawing a batch of frames, as many at once as there are cores.
    func drawing(from first: Int) throws -> (buffers: [CVPixelBuffer], done: DispatchGroup)? {
        guard first < sound.frames else { return nil }
        guard let pool = pixels.pixelBufferPool else { throw writer.error ?? VideoError.start }
        let buffers = try (0..<min(batch, sound.frames - first)).map { _ in
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let made else { throw VideoError.start }
            return made
        }
        let done = DispatchGroup()
        DispatchQueue.global(qos: .userInitiated).async(group: done) {
            DispatchQueue.concurrentPerform(iterations: buffers.count) { i in
                autoreleasepool {
                    CVPixelBufferLockBaseAddress(buffers[i], [])
                    picture.draw(first + i, in: canvas(w, h, data: CVPixelBufferGetBaseAddress(buffers[i]), row: CVPixelBufferGetBytesPerRow(buffers[i])))
                    CVPixelBufferUnlockBaseAddress(buffers[i], [])
                }
            }
        }
        return (buffers, done)
    }
    while next < sound.frames || !soundDone || named < songs.count {
        try Task.checkCancellation()
        guard writer.status == .writing else { throw writer.error ?? VideoError.start }
        var moved = false
        // The writer holds each track back until the others catch up, so all three are fed side by side.
        if named < songs.count, chapters.isReadyForMoreMediaData {
            let end = named + 1 < songs.count ? sound.starts[named + 1] : sound.length
            guard chapters.append(try chapterSample(songs[named].title, from: sound.starts[named], to: end, format)) else { throw writer.error ?? VideoError.start }
            named += 1
            if named == songs.count { chapters.markAsFinished() }
            moved = true
        }
        if !soundDone, audio.isReadyForMoreMediaData, Double(heard) / VideoSound.rate < Double(next) / Double(fps) + 2 || next >= sound.frames {
            if let buffer = try run.read() {
                guard audio.append(try sample(buffer, at: heard)) else { throw writer.error ?? VideoError.start }
                heard += Int(buffer.frameLength)
            } else { audio.markAsFinished(); soundDone = true }
            moved = true
        }
        if next < sound.frames, video.isReadyForMoreMediaData {
            if ready.isEmpty {
                if ahead == nil { ahead = try drawing(from: next) }
                ahead!.done.wait()
                ready = ahead!.buffers
                // The next frames are drawn while the writer takes these.
                ahead = try drawing(from: next + ready.count)
            }
            guard pixels.append(ready.removeFirst(), withPresentationTime: CMTime(value: Int64(next), timescale: Int32(fps))) else { throw writer.error ?? VideoError.start }
            next += 1
            if next == sound.frames { video.markAsFinished() }
            if next % 10 == 0 { progress(Double(next) / Double(sound.frames)) }
            moved = true
        }
        if moved { lastMove = Date() } else {
            guard lastMove.timeIntervalSinceNow > -60 else { throw VideoError.stuck }
            usleep(500)
        }
    }
    writer.endSession(atSourceTime: CMTime(value: Int64(heard), timescale: Int32(VideoSound.rate)))
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    guard writer.status == .completed else { throw writer.error ?? VideoError.start }
    progress(1)
}

private func check(_ status: OSStatus) throws { if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) } }

private func sample(_ buffer: AVAudioPCMBuffer, at frame: Int) throws -> CMSampleBuffer {
    var made: CMSampleBuffer?
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(VideoSound.rate)), presentationTimeStamp: CMTime(value: Int64(frame), timescale: Int32(VideoSound.rate)), decodeTimeStamp: .invalid)
    try check(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: buffer.format.formatDescription,
                                   sampleCount: CMItemCount(buffer.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &made))
    try check(CMSampleBufferSetDataBufferFromAudioBufferList(made!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList))
    return made!
}

/// A plain "tx3g" text track, which is what players read as chapters in an MP4.
private func chapterFormat() throws -> CMFormatDescription {
    var d: [UInt8] = []
    func put(_ n: Int, _ count: Int) { for i in (0..<count).reversed() { d.append(UInt8(n >> (8 * i) & 255)) } }
    put(64, 4); d += Array("tx3g".utf8); put(0, 6); put(1, 2)
    put(0, 4); put(1, 1); put(255, 1); put(0, 4)          // flags, centered, bottom, no background
    put(0, 8)                                            // text box
    put(0, 4); put(1, 2); put(0, 1); put(18, 1); put(0xFFFFFFFF, 4)   // style: font 1, 18 point, white
    put(18, 4); d += Array("ftab".utf8); put(1, 2); put(1, 2); put(5, 1); d += Array("Arial".utf8)
    var made: CMFormatDescription?
    try check(CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(allocator: nil, bigEndianTextDescriptionData: d, size: d.count, flavor: nil, mediaType: kCMMediaType_Text, formatDescriptionOut: &made))
    return made!
}
private func chapterSample(_ title: String, from start: Double, to end: Double, _ format: CMFormatDescription) throws -> CMSampleBuffer {
    let text = Array(title.utf8.prefix(1000)), data = [UInt8(text.count >> 8), UInt8(text.count & 255)] + text
    var block: CMBlockBuffer?, made: CMSampleBuffer?
    try check(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block))
    try check(CMBlockBufferReplaceDataBytes(with: data, blockBuffer: block!, offsetIntoDestination: 0, dataLength: data.count))
    let from = CMTime(seconds: start, preferredTimescale: 1000), to = CMTime(seconds: end, preferredTimescale: 1000)
    var timing = CMSampleTimingInfo(duration: to - from, presentationTimeStamp: from, decodeTimeStamp: .invalid), size = data.count
    try check(CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &made))
    return made!
}

/// "Hip-Hop · 2027", from what the file holds. Only the year of a full date is used.
private func details(_ url: URL) -> String {
    guard let tag = try? SongInfo.read(url) else { return "" }
    let year = tag[.year].trimmingCharacters(in: .whitespaces), genre = tag[.genre].trimmingCharacters(in: .whitespacesAndNewlines)
    return [genre, String(year.prefix(4))].filter { !$0.isEmpty }.joined(separator: " · ")
}
