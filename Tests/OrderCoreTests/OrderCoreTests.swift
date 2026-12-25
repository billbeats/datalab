import AVFoundation
import XCTest
@testable import OrderCore

final class OrderCoreTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A slice [from, to) in seconds of an endless sine, so slices of it join up exactly.
    func sine(_ name: String, db: Double = -23, rate: Double = 44100, channels: UInt32 = 2,
              from: Double = 0, to: Double = 5) throws -> QueueItem {
        let url = folder.appendingPathComponent(name + ".wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        var settings = format.settings
        settings[AVFormatIDKey] = kAudioFormatLinearPCM
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let first = Int(from * rate), count = Int(to * rate) - first
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for c in 0..<Int(channels) {
            for i in 0..<count {
                buffer.floatChannelData![c][i] = Float(pow(10, db / 20) * sin(2 * .pi * 997 * Double(first + i) / rate))
            }
        }
        try file.write(from: buffer)
        return QueueItem(id: UUID(), url: url)
    }

    func drain(_ feeder: RunFeeder) -> [Float] {
        var out: [Float] = []
        while let b = feeder.next() {
            out += UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))
        }
        return out
    }

    func testStereoSineReadsItsLevelAtEveryRate() throws {
        for rate in [44100.0, 48000, 96000] {
            let r = try analyze(sine("s\(rate)", rate: rate).url)
            XCTAssertEqual(r.integrated!, -23, accuracy: 0.1)
            XCTAssertEqual(r.peakDB, -23, accuracy: 0.05)
            XCTAssertEqual(r.duration, 5, accuracy: 0.001)
        }
    }

    func testMonoIsMeasuredAsHeardOnBothSides() throws {
        XCTAssertEqual(try analyze(sine("m", channels: 1).url).integrated!, -23, accuracy: 0.1)
    }

    func testQuietPassageIsGatedOut() {
        let loud = Array(repeating: Hop(energy: 0.01), count: 400)
        let quiet = Array(repeating: Hop(energy: 0.00001), count: 400)
        XCTAssertEqual(integratedLoudness(loud + quiet)!, integratedLoudness(loud)!, accuracy: 0.1)
    }

    func testJoinHasNoGapOrLostSample() throws {
        let a = try sine("a", from: 0, to: 1.2345), b = try sine("b", from: 1.2345, to: 2.5)
        let whole = try sine("w", from: 0, to: 2.5)
        let joined = drain(try RunFeeder(order: [a, b], start: a.id, at: 0))
        XCTAssertEqual(joined, drain(try RunFeeder(order: [whole], start: whole.id, at: 0)))
    }

    func testDifferentSampleRateIsConvertedToFullLength() throws {
        let a = try sine("a", to: 1), b = try sine("b", rate: 48000, to: 2)
        let feeder = try RunFeeder(order: [a, b], start: a.id, at: 0)
        XCTAssertEqual(Double(drain(feeder).count), 44100 * 3, accuracy: 64)
        XCTAssertEqual(feeder.song(at: 44100 + 22050).id, b.id)
        XCTAssertEqual(feeder.song(at: 44100 + 22050).seconds, 0.5, accuracy: 0.001)
        XCTAssertEqual(windowLoudness(feeder.heardHops(at: 44100 * 3, seconds: 1)), -23, accuracy: 0.2)
    }

    func testStartPartWayThrough() throws {
        let a = try sine("a", to: 3)
        let feeder = try RunFeeder(order: [a], start: a.id, at: 2)
        XCTAssertEqual(feeder.song(at: 0).seconds, 2)
        XCTAssertEqual(drain(feeder).count, 44100)
    }

    func testReorderChangesWhatComesNext() throws {
        let a = try sine("a", to: 1), b = try sine("b", to: 1), c = try sine("c", to: 1)
        let feeder = try RunFeeder(order: [a, b, c], start: a.id, at: 0)
        _ = feeder.next()
        XCTAssertTrue(feeder.reorder([a, c, b], heard: 0))
        _ = drain(feeder)
        XCTAssertEqual(feeder.segments.map(\.id), [a.id, c.id, b.id])
        XCTAssertFalse(feeder.reorder([a, b, c], heard: 100), "b is already queued after c")
        XCTAssertFalse(feeder.reorder([b, c], heard: 100), "the song being heard was removed")
        XCTAssertFalse(feeder.reorder([a, c, b, a], heard: 100), "a song was added after the queue ended")
        XCTAssertTrue(feeder.reorder([b, a, c], heard: 44100 * 1 + 5) == false)
    }

    func testUnreadableSongIsSkipped() throws {
        let a = try sine("a", to: 1), c = try sine("c", to: 1)
        let bad = QueueItem(id: UUID(), url: folder.appendingPathComponent("gone.wav"))
        let feeder = try RunFeeder(order: [a, bad, c], start: a.id, at: 0)
        XCTAssertEqual(drain(feeder).count, 88200)
        XCTAssertEqual(feeder.failed, [bad.id])
    }
}
