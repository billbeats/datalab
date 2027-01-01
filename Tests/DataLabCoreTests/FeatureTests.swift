import AppKit
import AVFoundation
import XCTest
@testable import DataLabCore

final class FeatureTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func wav(_ name: String, rate: Double = 44100, bits: Int = 16, seconds: Double = 1) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: bits, AVLinearPCMIsFloatKey: false])
        let n = Int(rate * seconds), b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(n))!
        b.frameLength = UInt32(n)
        for i in 0..<n {
            b.floatChannelData![0][i] = 0.5 * sin(Float(i) * 0.05)
            b.floatChannelData![1][i] = 0.3 * sin(Float(i) * 0.031)
        }
        try file.write(from: b)
        return url
    }
    func samples(_ url: URL) throws -> [Float] {
        let r = try SongReader(url: url); var out: [Float] = []
        while let b = try r.read() { for c in 0..<2 { out += UnsafeBufferPointer(start: b.floatChannelData![c], count: Int(b.frameLength)) } }
        return out
    }
    /// Left and right in turn, so files of different lengths can be compared.
    func frames(_ url: URL) throws -> [Float] {
        let r = try SongReader(url: url); var out: [Float] = []
        while let b = try r.read() { for i in 0..<Int(b.frameLength) { out.append(b.floatChannelData![0][i]); out.append(b.floatChannelData![1][i]) } }
        return out
    }
    func chunk(_ id: String, _ body: [UInt8]) -> Data {
        Data(id.utf8) + Data((0..<4).map { UInt8(body.count >> (8 * $0) & 255) }) + body + Data(count: body.count % 2)
    }
    func addChunks(_ url: URL, _ extra: Data) throws {
        var d = try Data(contentsOf: url) + extra
        let n = d.count - 8
        d.replaceSubrange(4..<8, with: (0..<4).map { UInt8(n >> (8 * $0) & 255) })
        try d.write(to: url)
    }

    func testWavInfoRoundTripKeepsAudioAndOtherChunks() throws {
        let url = try wav("a.wav"), before = try samples(url)
        let info = Data("INFO".utf8) + chunk("INAM", Array("Old\0".utf8)) + chunk("ISFT", Array("Studio One\0".utf8))
        try addChunks(url, chunk("bext", [1, 2, 3]) + chunk("LIST", [UInt8](info)))
        var tag = try SongInfo.read(url)
        XCTAssertEqual(tag[.title], "Old")
        for f in TagField.allCases { tag[f] = "Tëst 🎹 \(f)" }
        tag.cover = Data([0xff, 0xd8, 9])
        try SongInfo.write(tag, to: url)
        let back = try SongInfo.read(url), w = try WavFile(url: url)
        XCTAssertTrue(back.matches(tag))
        XCTAssertEqual(w.chunks.first { $0.id == "bext" }?.body, Data([1, 2, 3]))
        XCTAssertNotNil(try Data(contentsOf: url).range(of: Data("Studio One".utf8)))
        XCTAssertEqual(try samples(url), before)
        tag[.title] = ""
        try SongInfo.write(tag, to: url)
        XCTAssertEqual(try SongInfo.read(url)[.title], "")
        XCTAssertEqual(try WavFile(url: url).chunks.filter { $0.id == "LIST" }.count, 1)
    }

    func testUnfinishedWavIsLeftAlone() throws {
        let url = try wav("a.wav")
        let cut = try Data(contentsOf: url).dropLast(500)
        try cut.write(to: url)
        XCTAssertThrowsError(try SongInfo.write(ID3Tag(), to: url))
        XCTAssertEqual(try Data(contentsOf: url), Data(cut))
    }

    func testNumbering() {
        for (old, new) in ["3. Tomorrow": "5. Tomorrow", "03 - Tomorrow": "5. Tomorrow", "03 Tomorrow": "5. Tomorrow",
                           "3.Tomorrow": "5. Tomorrow", "03_Tomorrow": "5. Tomorrow", "12) Tomorrow": "5. Tomorrow",
                           "Tomorrow": "5. Tomorrow", "808 Dreams": "5. 808 Dreams", "24 Hours": "5. 24 Hours",
                           "2-Step": "5. 2-Step", "7.5 Miles": "5. 7.5 Miles", "808 - Dreams": "5. 808 - Dreams",
                           "4. 808 Dreams": "5. 808 Dreams", "4. 24 Hours": "5. 24 Hours", "1999": "5. 1999", "7": "5. 7"] {
            XCTAssertEqual(numberedName(old, place: 5), new)
        }
        let list = (1...10).map { String(format: "%02d Song", $0) }
        XCTAssertEqual(numberedName("10 Song", place: 1, among: list), "1. Song")
        XCTAssertEqual(numberedName("24 Hours", place: 1, among: list), "1. 24 Hours")
        XCTAssertEqual(numberedName("24 Hours", place: 1, replace: true), "1. Hours")
        XCTAssertEqual(numberedName("9. Lives", place: 1, replace: false), "1. 9. Lives")
    }

    func testRenameAllSwapsAndNeverOverwrites() throws {
        func at(_ n: String) -> URL { folder.appendingPathComponent(n) }
        for n in ["1. X.wav", "2. X.wav", "c.wav"] { try Data(n.utf8).write(to: at(n)) }
        XCTAssertThrowsError(try renameAll([(at("1. X.wav"), at("z.wav")), (at("2. X.wav"), at("c.wav"))]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: at("1. X.wav").path))
        try renameAll([(at("1. X.wav"), at("2. X.wav")), (at("2. X.wav"), at("1. X.wav"))])
        XCTAssertEqual(try String(contentsOf: at("1. X.wav"), encoding: .utf8), "2. X.wav")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["1. X.wav", "2. X.wav", "c.wav"])
    }

    func testExports() throws {
        let source = try wav("s.wav", rate: 48000, bits: 24, seconds: 3)
        var tag = ID3Tag(); tag[.title] = "Hello"; tag.cover = Data([0xff, 0xd8, 1])
        try SongInfo.write(tag, to: source)
        let original = try Data(contentsOf: source)
        for kind in ExportKind.allCases {
            let out = folder.appendingPathComponent("\(kind.rawValue).\(kind.fileExtension)")
            XCTAssertTrue(try exportSong(source, as: kind, to: out))
            let f = try AVAudioFile(forReading: out)
            XCTAssertEqual(f.fileFormat.sampleRate, kind == .cd ? 44100 : 48000)
            XCTAssertEqual(Double(f.length) / f.fileFormat.sampleRate, 3, accuracy: 0.002, kind.rawValue)
            XCTAssertTrue(try SongInfo.read(out).matches(tag))
            if kind == .wav24 { XCTAssertEqual(try samples(out), try samples(source)) }
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testCDSourcePassesThroughExactly() throws {
        let source = try wav("s.wav"), out = folder.appendingPathComponent("o.wav")
        try exportSong(source, as: .cd, to: out)
        XCTAssertEqual(try samples(out), try samples(source))
    }

    func testSideJoinsSongsExactly() throws {
        let a = try wav("a.wav", rate: 48000, bits: 24, seconds: 2), b = try wav("b.wav", rate: 48000, bits: 24, seconds: 3)
        let songs = [SideSong(url: a, title: "One"), SideSong(url: b, title: "Two")]
        var tag = ID3Tag(); tag[.title] = "Side A"; tag[.album] = "Album"
        let out = folder.appendingPathComponent("side.wav")
        let side = try exportSide(songs, as: .wav24, to: out, tag: tag)
        XCTAssertTrue(try frames(out) == frames(a) + frames(b))
        XCTAssertEqual(side.starts, [0, 2]); XCTAssertEqual(side.length, 5); XCTAssertTrue(side.tagged)
        XCTAssertEqual(try SongInfo.read(out)[.album], "Album")
        XCTAssertThrowsError(try exportSide(songs, as: .wav24, to: out, tag: tag))
        XCTAssertEqual(try AVAudioFile(forReading: out).length, 240000)
        for kind in [ExportKind.cd, .mp3] {
            let url = folder.appendingPathComponent("side \(kind.rawValue)." + kind.fileExtension)
            let made = try exportSide(songs, as: kind, to: url, tag: tag), file = try AVAudioFile(forReading: url)
            XCTAssertEqual(Double(file.length) / file.fileFormat.sampleRate, 5, accuracy: 0.002, kind.rawValue)
            XCTAssertEqual(made.starts[1], 2, accuracy: 0.002)
        }
        let list = trackList(album: "Album", artist: "Me", sides: [("A", "side.wav", songs, side)])
        XCTAssertTrue(list.contains("A2   00:02   00:03   Two"), list)
        XCTAssertEqual(chapterList(album: "Album", artist: "", file: "Album.wav", songs: songs, result: side), "Album\n\nFile: Album.wav\nTotal: 0:05\n\n0:00 One\n0:02 Two\n")
        let long = SideResult(starts: [0, 3661.9], length: 4000, tagged: true)
        XCTAssertTrue(chapterList(album: "", artist: "", file: "x", songs: songs, result: long).hasSuffix("0:00 One\n1:01:01 Two\n"))
    }

    func testSideMixesRatesAndNamesABadSong() throws {
        let a = try wav("a.wav"), b = try wav("b.wav", rate: 48000, bits: 24, seconds: 2), bad = folder.appendingPathComponent("bad.wav")
        try Data("no".utf8).write(to: bad)
        let out = folder.appendingPathComponent("side.wav")
        _ = try exportSide([SideSong(url: a, title: "One"), SideSong(url: b, title: "Two")], as: .wav24, to: out, tag: ID3Tag())
        XCTAssertEqual(try AVAudioFile(forReading: out).fileFormat.sampleRate, 48000)
        let cd = folder.appendingPathComponent("cd.wav")
        _ = try exportSide([SideSong(url: b, title: "Two"), SideSong(url: a, title: "One")], as: .cd, to: cd, tag: ID3Tag())
        let whole = try frames(cd), one = try frames(a)
        XCTAssertTrue(Array(whole.suffix(one.count)) == one, "a CD-ready song passes through unchanged beside one that is converted")
        let broken = folder.appendingPathComponent("broken.wav")
        XCTAssertThrowsError(try exportSide([SideSong(url: a, title: "One"), SideSong(url: bad, title: "Two")], as: .cd, to: broken, tag: ID3Tag())) {
            XCTAssertTrue($0.localizedDescription.hasPrefix("Two: "))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: broken.path))
    }

    func testExportFolderIsAlwaysNew() throws {
        XCTAssertEqual(try makeExportFolder("CD WAV", in: folder).lastPathComponent, "CD WAV")
        XCTAssertEqual(try makeExportFolder("CD WAV", in: folder).lastPathComponent, "CD WAV 2")
    }

    func testAlbumInfoChangesOnlyWhatWasEdited() throws {
        let a = try wav("a.wav"), b = try wav("b.wav")
        var one = ID3Tag(), two = ID3Tag()
        one[.title] = "One"; one[.track] = "1"; one[.artist] = "Someone"; one[.album] = "Old"; one[.lyrics] = "la"; one[.genre] = "Rap"
        two[.title] = "Two"; two[.track] = "2"; two[.artist] = "Someone feat. X"; two[.album] = "Old"; two[.isrc] = "US1"; two[.genre] = "Rap"
        two.cover = Data([0xff, 0xd8, 1])
        try SongInfo.write(one, to: a); try SongInfo.write(two, to: b)
        let info = AlbumInfo([one, two])
        XCTAssertEqual(info.mixed, [.artist]); XCTAssertTrue(info.mixedCover)
        XCTAssertEqual(info.shared[.album], "Old")
        var edit = info.shared
        XCTAssertFalse(info.hasChanges(in: edit))
        edit[.album] = "New"; edit[.year] = "2026"; edit[.genre] = ""
        for url in [a, b] { try info.write(edit, to: url) }
        for var (url, want) in [(a, one), (b, two)] {
            want[.album] = "New"; want[.year] = "2026"; want[.genre] = ""
            XCTAssertTrue(try SongInfo.read(url).matches(want))
        }
        edit.cover = Data([0xff, 0xd8, 7])
        for url in [a, b] { try info.write(edit, to: url); XCTAssertEqual(try SongInfo.read(url).cover, edit.cover) }
    }

    func testTitlesAndSides() {
        XCTAssertEqual(titleFromName("1. Tomorrow"), "Tomorrow")
        XCTAssertEqual(titleFromName("24 Hours"), "24 Hours")
        XCTAssertEqual(titleFromName("4. 24 Hours"), "24 Hours")
        XCTAssertEqual(balancedSplit([48, 154, 164, 158, 170, 130, 145, 187, 180, 220]), 6)
        XCTAssertEqual(balancedSplit([500, 10, 10]), 1)
        XCTAssertEqual(balancedSplit([10, 10, 500]), 2)
        XCTAssertEqual(balancedSplit([10]), 1)
    }

    func testExportSetsTitleAndSavesArtwork() throws {
        let a = try wav("a.wav"), b = try wav("b.wav")
        var tag = ID3Tag(); tag[.title] = "Stale"; tag[.artist] = "Me"; tag.cover = Data([0x89, 0x50, 4, 5])
        try SongInfo.write(tag, to: a)
        let out = folder.appendingPathComponent("o.mp3"), copy = folder.appendingPathComponent("p.mp3")
        XCTAssertTrue(try exportSong(a, as: .mp3, to: out, title: "Fresh"))
        XCTAssertTrue(try exportSong(out, as: .mp3, to: copy, title: "Fresher"))
        XCTAssertEqual(try SongInfo.read(out)[.title], "Fresh")
        XCTAssertEqual(try SongInfo.read(copy)[.title], "Fresher")
        XCTAssertEqual(try SongInfo.read(copy)[.artist], "Me")
        XCTAssertEqual(try SongInfo.read(a)[.title], "Stale")
        XCTAssertEqual(try exportCovers([(b, "b")], to: folder), [])
        let one = try exportCovers([(a, "a"), (b, "b"), (out, "o")], to: folder)
        XCTAssertEqual(one.map(\.lastPathComponent), ["Cover.png"])
        XCTAssertEqual(try Data(contentsOf: one[0]), tag.cover)
        tag.cover = Data([0xff, 0xd8, 9]); try SongInfo.write(tag, to: b)
        XCTAssertEqual(try exportCovers([(a, "1. A"), (b, "2. B")], to: folder).map(\.lastPathComponent), ["Cover - 1. A.png", "Cover - 2. B.jpg"])
    }

    func testTempoAndKey() throws {
        // A click at 92 BPM over an A minor chord.
        let url = folder.appendingPathComponent("t.wav"), rate = 44100.0, n = Int(rate * 24)
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
            let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(n))!
            b.frameLength = UInt32(n)
            for i in 0..<n {
                let t = Double(i) / rate, since = t.truncatingRemainder(dividingBy: 60 / 92)
                let chord = [110.0, 220, 261.63, 329.63].reduce(0) { $0 + sin(2 * .pi * $1 * t) } * 0.08
                b.floatChannelData![0][i] = Float(chord + exp(-since * 90) * 0.5 * Double.random(in: -1...1))
            }
            try file.write(from: b)
        }
        let heard = try detectTempoKey(url)
        XCTAssertEqual(heard.bpm, 92); XCTAssertEqual(heard.key, "Am")
        XCTAssertNil(try detectTempoKey(try wav("short.wav")).bpm)
    }

    func testFillsOnlyEmptyFields() throws {
        let a = try wav("fa.wav"), b = try wav("fb.wav"), out = folder.appendingPathComponent("f.mp3")
        var tag = ID3Tag(); tag[.artist] = "Me"; tag[.key] = "Fm"
        try SongInfo.write(tag, to: a)
        let fill: [TagField: String] = [.bpm: "82", .key: "Bbm"]
        XCTAssertTrue(try exportSong(a, as: .mp3, to: out, fill: fill))
        XCTAssertEqual(try SongInfo.read(out)[.bpm], "82"); XCTAssertEqual(try SongInfo.read(out)[.key], "Fm")
        XCTAssertEqual(try SongInfo.read(a)[.bpm], "")
        let info = AlbumInfo([try SongInfo.read(a), try SongInfo.read(b)])
        for url in [a, b] { try info.write(info.shared, fill: fill, to: url) }
        XCTAssertEqual(try SongInfo.read(a)[.key], "Fm"); XCTAssertEqual(try SongInfo.read(b)[.key], "Bbm")
        XCTAssertEqual(try SongInfo.read(a)[.artist], "Me"); XCTAssertEqual(try SongInfo.read(b)[.bpm], "82")
    }

    func testSetChangesOneField() throws {
        let a = try wav("s.wav")
        var tag = ID3Tag(); tag[.artist] = "Old"; tag[.album] = "Keep"; tag.cover = Data([0xff, 0xd8, 1])
        try SongInfo.write(tag, to: a)
        // A full date stays when only its year is given again.
        var dated = try SongInfo.read(a); dated[.year] = "2026-12-23"; try SongInfo.write(dated, to: a)
        try AlbumInfo.set(.year, to: "2026", in: a); XCTAssertEqual(try SongInfo.read(a)[.year], "2026-12-23")
        try AlbumInfo.set(.year, to: "2027", in: a); XCTAssertEqual(try SongInfo.read(a)[.year], "2027")
        dated[.year] = ""; try SongInfo.write(dated, to: a)
        try AlbumInfo.set(.artist, to: "Noir Grime", in: a)
        let now = try SongInfo.read(a)
        XCTAssertEqual(now[.artist], "Noir Grime"); XCTAssertEqual(now[.album], "Keep"); XCTAssertEqual(now.cover, tag.cover)
        let new = Data([0x89, 0x50, 7, 7])
        try AlbumInfo.setCover(new, in: a)
        XCTAssertEqual(try SongInfo.read(a).cover, new); XCTAssertEqual(try SongInfo.read(a)[.artist], "Noir Grime")
        let stamp = try FileManager.default.attributesOfItem(atPath: a.path)[.systemFileNumber] as? Int
        try AlbumInfo.set(.artist, to: "Noir Grime", in: a)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: a.path)[.systemFileNumber] as? Int, stamp)
    }

    func testTrackNumbers() throws {
        XCTAssertEqual(trackNumber(3, of: 10, was: ""), "3")
        XCTAssertEqual(trackNumber(3, of: 10, was: "7"), "3")
        XCTAssertEqual(trackNumber(3, of: 10, was: "7/12"), "3/10")
        let a = try wav("n.wav"), out = folder.appendingPathComponent("n.mp3")
        var tag = ID3Tag(); tag[.track] = "9"; tag[.artist] = "Me"
        try SongInfo.write(tag, to: a)
        XCTAssertTrue(try exportSong(a, as: .mp3, to: out, track: "2"))
        XCTAssertEqual(try SongInfo.read(out)[.track], "2"); XCTAssertEqual(try SongInfo.read(a)[.track], "9")
        let info = AlbumInfo([tag])
        try info.write(info.shared, to: a); XCTAssertEqual(try SongInfo.read(a)[.track], "9")
        try info.write(info.shared, track: "4", to: a); XCTAssertEqual(try SongInfo.read(a)[.track], "4")
    }

    func tone(_ name: String, hz: Double, left: Float, right: Float, seconds: Double = 6) throws -> URL {
        let url = folder.appendingPathComponent(name), n = Int(48000 * seconds)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(n))!
        b.frameLength = UInt32(n)
        for i in 0..<n {
            let v = Float(sin(2 * .pi * hz * Double(i) / 48000 + .pi / 4))
            b.floatChannelData![0][i] = v * left; b.floatChannelData![1][i] = v * right
        }
        try file.write(from: b)
        return url
    }

    func testMixReadings() throws {
        // A quarter of the sample rate at 45 degrees: samples reach 0.707 of the real peak.
        let peak = try analyze(tone("p.wav", hz: 12000, left: 0.5, right: 0.5)).mix
        XCTAssertEqual(try XCTUnwrap(peak.truePeak), -6.02, accuracy: 0.2)
        let same = try analyze(tone("s.wav", hz: 1000, left: 0.5, right: 0.5)).mix
        XCTAssertNil(same.width); XCTAssertEqual(try XCTUnwrap(same.correlation), 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(same.monoLoss), 0, accuracy: 0.01); XCTAssertEqual(try XCTUnwrap(same.range), 0, accuracy: 0.1)
        // Mean square 0.125 over two octaves, against the song's own loudness.
        XCTAssertEqual(try XCTUnwrap(same.bands[Band.mid.rawValue]), 10 * log10(0.125 / 2) - same.loudness!, accuracy: 0.1)
        let left = try analyze(tone("l.wav", hz: 80, left: 0.5, right: 0)).mix
        XCTAssertEqual(try XCTUnwrap(left.width), 0, accuracy: 0.01); XCTAssertEqual(try XCTUnwrap(left.monoLoss), 3.01, accuracy: 0.05)
        let flipped = try analyze(tone("f.wav", hz: 80, left: 0.5, right: -0.5)).mix
        XCTAssertEqual(try XCTUnwrap(flipped.lowEnd), -1, accuracy: 0.001)
        XCTAssertTrue(mixNotes(flipped, against: same).contains { $0.about == .lowEnd && $0.serious })
    }

    func testMixNotesFlagTheOddSongOut() {
        var a = Mix(); a.loudness = -9; a.punch = 8; a.truePeak = -1.5; a.bands = [1, 2, 3, 4, 5, 6]
        var b = a; b.loudness = -12; b.bands[0] = 5; b.punch = 5
        let rest = middleMix([a, a, b])
        XCTAssertEqual(rest.loudness, -9); XCTAssertEqual(mixNotes(a, against: rest), [])
        let notes = mixNotes(b, against: rest)
        XCTAssertEqual(notes.map(\.about), [.loudness, .band(.sub), .punch]); XCTAssertEqual(notes.map(\.serious), [true, true, false])
        XCTAssertTrue(notes[0].text.contains("3.0 LU quieter"))
    }

    func testTrimLeavesTheRestOutOfTheReading() throws {
        // A quiet intro of 5 seconds, then 10 loud seconds.
        let url = folder.appendingPathComponent("trim.wav"), format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: format.settings), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 720_000)!
            b.frameLength = 720_000
            for i in 0..<720_000 { for c in 0..<2 { b.floatChannelData![c][i] = Float(sin(2 * .pi * 1000 * Double(i) / 48000)) * (i < 240_000 ? 0.25 : 0.5) } }
            try file.write(from: b)
        }
        var song = try analyze(url)
        let loud = try measurePart(url, 5...15), quiet = try measurePart(url, 0...5)
        XCTAssertEqual(loud.integrated! - quiet.integrated!, 6.02, accuracy: 0.05)
        XCTAssertLessThan(song.integrated!, loud.integrated! - 0.5)
        XCTAssertEqual(quiet.peakDB, -12.04, accuracy: 0.05)
        song.trimmed = loud
        XCTAssertEqual(song.integrated, loud.integrated); XCTAssertEqual(song.mix, loud.mix); XCTAssertEqual(song.duration, 15, accuracy: 0.01)
        XCTAssertEqual(song.shape.count, 150)
    }

    func testAlbumLoudnessIsAllSongsAsOne() throws {
        let a = try analyze(tone("a.wav", hz: 1000, left: 0.5, right: 0.5)), b = try analyze(tone("b.wav", hz: 1000, left: 0.25, right: 0.25))
        let both = try XCTUnwrap(gatedLoudness(a.reading.blocks + b.reading.blocks))
        // Equal lengths: the average of the two powers.
        XCTAssertEqual(both, a.integrated! + 10 * log10((1 + 0.25) / 2), accuracy: 0.02)
        XCTAssertNil(gatedLoudness([]))
    }

    func testToneCurveAndWidths() throws {
        let mix = try analyze(tone("t.wav", hz: 1016, left: 0.5, right: 0.5)).mix   // point 34
        XCTAssertEqual(mix.tone.indices.max { mix.tone[$0]! < mix.tone[$1]! }, 34)
        XCTAssertEqual(mix.tone[34]!, 10 * log10(0.125 * 6) - mix.loudness!, accuracy: 0.2)
        XCTAssertEqual(mix.widths[Band.mid.rawValue]!, monoFloor, accuracy: 0.01)
        let side = try analyze(tone("side.wav", hz: 1016, left: 0.5, right: 0)).mix
        XCTAssertEqual(side.widths[Band.mid.rawValue]!, 0, accuracy: 0.01)

        var flat = Mix(), odd = Mix()
        flat.tone = toneHz.map { _ in -10 }
        odd.tone = toneHz.indices.map { (10...15).contains($0) ? -2 : (40...43).contains($0) ? -20 : -10 }
        let range = toneRange([flat, flat, flat, flat, flat, odd])
        XCTAssertEqual(range[0], -13 ... -7); XCTAssertEqual(toneSpans(flat.tone, outside: range), [])
        let spans = toneSpans(odd.tone, outside: range)
        XCTAssertEqual(spans.map(\.over), [-7, 5]); XCTAssertTrue(spans[1].hz.contains(toneHz[12])); XCTAssertTrue(spans[0].hz.contains(toneHz[41]))
    }

    func testGoalsAgreeWithTheNotes() {
        var a = Mix(); a.loudness = -9; a.punch = 8; a.truePeak = -1.5; a.range = 2; a.width = -15; a.bands = [1, 2, 3, 4, 5, 6]
        var b = a; b.loudness = -12; b.truePeak = 0.4; b.range = 8; b.width = -20; b.bands[0] = 5; b.punch = 5; b.lowEnd = -0.5
        let abouts: [MixNote.About] = [.loudness, .truePeak, .punch, .range, .width, .lowEnd] + Band.allCases.map { .band($0) }
        for about in abouts {
            XCTAssertNil(goal(about, a, against: a)?.fix)
            XCTAssertEqual(goal(about, b, against: a)?.note, mixNotes(b, against: a).first { $0.about == about })
        }
        XCTAssertEqual(goal(.loudness, b, against: a)?.good.hasPrefix("-10.0 to -8.0 LUFS"), true)
        XCTAssertEqual(goal(.range, b, against: a)?.good.hasPrefix("0.0 to 5.0 LU"), true)
        XCTAssertEqual(goal(.loudness, b, against: a)?.fix?.contains("Bring it up about 3.0 dB"), true)
        XCTAssertEqual(goal(.truePeak, b, against: nil)?.fix?.contains("ceiling to -1 dBTP"), true)
        XCTAssertNil(goal(.loudness, b, against: nil)); XCTAssertNil(goal(.band(.sub), b, against: nil))
        XCTAssertEqual(goal(.band(.sub), b, against: a)?.note?.serious, true); XCTAssertNil(goal(.band(.bass), b, against: a)?.note)
    }

    /// Two minutes at 120 BPM: clicks throughout, quiet but for a full part from 40 to 72 seconds.
    func beatSong() throws -> URL {
        let url = folder.appendingPathComponent("beat.wav"), n = 48000 * 120
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!, file = try AVAudioFile(forWriting: url, settings: format.settings)
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(n))!
        b.frameLength = UInt32(n)
        var noise = SystemRandomNumberGenerator()
        for i in 0..<n {
            let t = Double(i) / 48000, full = t >= 40 && t < 72, beat = t.truncatingRemainder(dividingBy: 0.5), first = Int(t / 0.5) % 4 == 0
            var v = exp(-beat * 30) * sin(2 * .pi * 60 * beat) * (first ? 1 : 0.5) * (full ? 0.8 : 0.25)
            if full { v += Double.random(in: -0.1...0.1, using: &noise) * exp(-beat * 6) + 0.1 * sin(2 * .pi * 440 * t) }
            b.floatChannelData![0][i] = Float(v); b.floatChannelData![1][i] = Float(v)
        }
        try file.write(from: b)
        return url
    }

    func testTeaserFindsTheFullPart() throws {
        let map = try SongMap(try beatSong(), bpm: 120)
        for (seconds, length) in [(15.0, 14.0), (30, 30)] {
            let best = map.best(seconds)[0]
            XCTAssertEqual(best.length, length, accuracy: 0.001)
            XCTAssertGreaterThan(best.start, 39.8); XCTAssertLessThan(best.start + length, 72.2)
            // On a beat, or a hair before it.
            let off = (best.start / 0.5).rounded() * 0.5 - best.start
            XCTAssertGreaterThan(off, -0.02); XCTAssertLessThan(off, 0.1)
        }
        XCTAssertEqual(map.part(near: 500, seconds: 15).start, 106, accuracy: 0.1)
        XCTAssertEqual(map.part(near: -3, seconds: 15).start, 0)
        // A song shorter than the teaser is used whole.
        let short = try SongMap(try wav("short.wav", seconds: 6), bpm: 120)
        XCTAssertEqual(short.best(15), [TeaserPart(start: 0, length: short.length)])
        XCTAssertEqual(short.best(60)[0].length, 6, accuracy: 0.01)
    }

    func testFreeName() throws {
        XCTAssertEqual(freeName("1. A - Teaser Tall", "mp4", in: folder).lastPathComponent, "1. A - Teaser Tall.mp4")
        for n in ["1. A - Teaser Tall.mp4", "1. A - Teaser Tall 2.mp4"] { try Data().write(to: folder.appendingPathComponent(n)) }
        XCTAssertEqual(freeName("1. A - Teaser Tall", "mp4", in: folder).lastPathComponent, "1. A - Teaser Tall 3.mp4")
    }

    func testTeaserVideo() async throws {
        let song = try beatSong(), before = try Data(contentsOf: song), part = TeaserPart(start: 40, length: 4)
        for (look, message, site) in [(TeaserLook.cover, "Out Now", "https://www.example.com/"), (.poster, "", ""), (.record, "", "example.com"), (.poster, String(repeating: "Coming soon ", count: 6), "")] {
            let out = folder.appendingPathComponent("\(look.rawValue) \(message.count).mp4")
            let words = TeaserWords(title: "A Rather Long Song Title For Two Lines", artist: "", album: "", message: message, site: site)
            try exportTeaser(song, part: part, look: look, words: words, cover: nil, to: out)
            let asset = AVURLAsset(url: out), tracks = try await asset.load(.tracks)
            XCTAssertEqual(Set(tracks.map(\.mediaType)), [.video, .audio])
            let size = try await tracks.first { $0.mediaType == .video }!.load(.naturalSize)
            XCTAssertEqual(size, CGSize(width: 1080, height: 1920))
            let length = try await asset.load(.duration).seconds
            XCTAssertEqual(length, 4, accuracy: 0.05)
            XCTAssertThrowsError(try exportTeaser(song, part: part, look: look, words: words, cover: nil, to: out))
        }
        for look in TeaserLook.allCases {
            let out = folder.appendingPathComponent("square \(look.rawValue).mp4")
            try exportTeaser(song, part: part, look: look, shape: .square, words: TeaserWords(title: "A", artist: "B", album: "", message: look == .cover ? "" : "Out Now", site: ""), cover: nil, to: out)
            let size = try await AVURLAsset(url: out).loadTracks(withMediaType: .video)[0].load(.naturalSize)
            XCTAssertEqual(size, CGSize(width: 1080, height: 1080))
        }
        XCTAssertEqual(TeaserWords(title: "", artist: "", album: "", message: "", site: " https://www.example.com/ ").shownSite, "example.com")
        XCTAssertEqual(try Data(contentsOf: song), before)
        let stopped = folder.appendingPathComponent("stopped.mp4")
        let words = TeaserWords(title: "A", artist: "", album: "", message: "", site: "")
        let work = Task.detached { try exportTeaser(song, part: TeaserPart(start: 0, length: 60), look: .cover, words: words, cover: nil, to: stopped) { if $0 > 0.1 { withUnsafeCurrentTask { $0?.cancel() } } } }
        if case .success = await work.result { XCTFail("was not stopped") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: stopped.path))
    }

    func testVideoHasEverySongAsAChapter() async throws {
        let a = try tone("a.wav", hz: 60, left: 0.5, right: 0.5, seconds: 4), b = try tone("b.wav", hz: 1000, left: 0.25, right: 0.25, seconds: 4)
        let songs = [SideSong(url: a, title: "One"), SideSong(url: b, title: "Tëacher’s Pet 🎹"), SideSong(url: a, title: "A Very Long Song Title That Needs a Second Line (Remix)")]
        let each = try AVAudioFile(forReading: a), seconds = Double(each.length) / each.fileFormat.sampleRate
        for shape in VideoShape.allCases {
            let out = folder.appendingPathComponent(shape.rawValue + ".mp4"), thumb = folder.appendingPathComponent(shape.rawValue + ".jpg")
            let made = try exportVideo(songs, shape: shape, album: "Proof", artist: "Someone", cover: nil, to: out, thumbnail: thumb)
            XCTAssertEqual(made.starts[1], seconds, accuracy: 0.01); XCTAssertEqual(made.length, seconds * 3, accuracy: 0.02)
            let film = AVURLAsset(url: out), length = try await film.load(.duration).seconds
            XCTAssertEqual(length, made.length, accuracy: 0.05)
            let size = try await film.loadTracks(withMediaType: .video)[0].load(.naturalSize)
            XCTAssertEqual(size, CGSize(width: shape.size.width, height: shape.size.height))
            let languages = try await film.load(.availableChapterLocales)
            let groups = try await film.loadChapterMetadataGroups(withTitleLocale: try XCTUnwrap(languages.first))
            var names: [String] = []
            for g in groups { for item in g.items where item.commonKey == .commonKeyTitle { if let name = try await item.load(.stringValue) { names.append(name) } } }
            XCTAssertEqual(names, songs.map(\.title))
            for (g, start) in zip(groups, made.starts) { XCTAssertEqual(g.timeRange.start.seconds, start, accuracy: 0.01) }
            XCTAssertEqual(NSImageRep(contentsOf: thumb)?.pixelsWide, 3840)
            // A second export never replaces the first.
            XCTAssertThrowsError(try exportVideo(songs, shape: shape, album: "", artist: "", cover: nil, to: out, thumbnail: nil))
            XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["Square.jpg", "Square.mp4", "Tall.jpg", "Tall.mp4", "Wide.jpg", "Wide.mp4", "a.wav", "b.wav"])
        // A song that can't be read is named, and nothing is left behind.
        let bad = folder.appendingPathComponent("bad.wav"), gone = folder.appendingPathComponent("gone.mp4")
        try Data("nope".utf8).write(to: bad)
        XCTAssertThrowsError(try exportVideo([songs[0], SideSong(url: bad, title: "Broken")], shape: .wide, album: "", artist: "", cover: nil, to: gone, thumbnail: nil)) {
            XCTAssertEqual(($0 as? SideError)?.title, "Broken")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
        // Stopping partway leaves nothing behind either.
        let stopped = folder.appendingPathComponent("stopped.mp4"), songsAgain = songs
        let work = Task.detached { try exportVideo(songsAgain, shape: .wide, album: "", artist: "", cover: nil, to: stopped, thumbnail: nil) { if $0 > 0.3 { withUnsafeCurrentTask { $0?.cancel() } } } }
        do { _ = try await work.value; XCTFail("not stopped") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("stopped") || $0.hasPrefix("gone") })
    }

    func testWorkSideBySideKeepsItsOrderAndStops() async {
        struct Bad: Error {}
        let work: [@Sendable () throws -> Int] = (0..<40).map { i in { usleep(UInt32((40 - i) * 100)); if i == 7 { throw Bad() }; return i } }
        let results = await sideBySide(work)
        XCTAssertEqual(results.map { try? $0?.get() }, (0..<40).map { $0 == 7 ? nil : $0 })
        let slow: [@Sendable () throws -> Int] = (0..<200).map { i in { usleep(20000); try Task.checkCancellation(); return i } }
        let job = Task { await sideBySide(slow) }
        try? await Task.sleep(for: .milliseconds(60))
        job.cancel()
        let stopped = await job.value
        XCTAssertNil(stopped.last!, "work left over is not started after a stop")
        XCTAssertTrue(stopped.contains { if case .failure(let e)? = $0 { e is CancellationError } else { false } })
    }
}
