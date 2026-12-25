import XCTest
@testable import DataLabCore

final class TagTests: XCTestCase {
    var folder: URL!
    let audio = Data([0xff, 0xfb, 0x90, 0x00]) + Data((0..<4000).map { UInt8($0 % 251) })
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }
    func file(_ data: Data, _ name: String = "a.mp3") throws -> URL {
        let url = folder.appendingPathComponent(name); try data.write(to: url); return url
    }
    func frame(_ id: String, _ body: [UInt8], flags: [UInt8] = [0, 0]) -> [UInt8] {
        Array(id.utf8) + [0, 0, UInt8(body.count >> 8), UInt8(body.count & 255)] + flags + body
    }
    func tag(_ version: UInt8, _ body: [UInt8], flags: UInt8 = 0) -> Data {
        Data(Array("ID3".utf8) + [version, 0, flags, 0, 0, UInt8(body.count >> 7), UInt8(body.count & 127)] + body)
    }

    func testEveryFieldRoundTripsIncludingAccentsAndEmoji() throws {
        let url = try file(audio)
        var t = try ID3Tag(url: url)
        for f in TagField.allCases { t[f] = "Værdi 🎹 \(f)" }
        t.cover = Data([0x89, 0x50, 1, 0, 0, 2])
        try t.write(to: url)
        let r = try ID3Tag(url: url)
        for f in TagField.allCases { XCTAssertEqual(r[f], "Værdi 🎹 \(f)") }
        XCTAssertEqual(r.cover, Data([0x89, 0x50, 1, 0, 0, 2]))
        XCTAssertEqual(try Data(contentsOf: url).suffix(audio.count), audio)
    }

    func testUntouchedFramesKeptAndClearingRemoves() throws {
        let priv = frame("PRIV", [1, 2, 3, 0xff, 0, 9]), norm = frame("COMM", [0] + Array("engiTunNORM\0 0001".utf8))
        let url = try file(tag(3, priv + norm + frame("TIT2", [0] + Array("Old".utf8)) + [0, 0, 0]) + audio)
        var t = try ID3Tag(url: url)
        XCTAssertEqual(t[.title], "Old"); XCTAssertEqual(t[.comment], "")
        t[.title] = ""; t[.comment] = "Mine"
        try t.write(to: url)
        let data = try Data(contentsOf: url)
        XCTAssertNotNil(data.range(of: Data(priv))); XCTAssertNotNil(data.range(of: Data(norm)))
        XCTAssertNil(data.range(of: Data("TIT2".utf8)))
        XCTAssertEqual(try ID3Tag(url: url)[.comment], "Mine")
        XCTAssertEqual(data.suffix(audio.count), audio)
    }

    func testVersion4YearAndUnsync() throws {
        let body = frame("TDRC", [3] + Array("2025-04-01".utf8)) + frame("PRIV", [0xff, 0, 0xe0], flags: [0, 2])
        var t = try ID3Tag(data: tag(4, body) + audio)
        XCTAssertEqual(t[.year], "2025-04-01")
        XCTAssertEqual(t.frames[1].body, Data([0xff, 0xe0]))
        t[.year] = "2026"
        XCTAssertEqual(t.frames.map(\.id), ["TDRC", "PRIV"])
    }

    func testVersion2IsUpgraded() throws {
        let t = try ID3Tag(data: tag(2, Array("TT2".utf8) + [0, 0, 4, 0] + Array("Hey".utf8)) + audio)
        XCTAssertEqual(t[.title], "Hey")
        XCTAssertEqual(try ID3Tag(data: t.serialized() + audio)[.title], "Hey")
    }

    func testDamagedOrFakeFilesAreRefused() {
        XCTAssertThrowsError(try ID3Tag(data: tag(3, frame("TIT2", [0, 65]) + [7, 7, 7]) + audio))
        XCTAssertThrowsError(try ID3Tag(data: Data("RIFF1234WAVE".utf8)))
    }

    func testGenreNumberAndOldTailTag() throws {
        let tail = Data("TAG".utf8) + Data(count: 125)
        let url = try file(tag(3, frame("TCON", [0] + Array("(17)".utf8))) + audio + tail)
        var t = try ID3Tag(url: url)
        XCTAssertEqual(t[.genre], "Rock")
        t[.title] = "New"; try t.write(to: url)
        XCTAssertEqual(try Data(contentsOf: url).suffix(125).prefix(3), Data("New".utf8))
    }

    func testRename() throws {
        let a = try file(audio, "a.mp3"); _ = try file(audio, "b.mp3")
        XCTAssertThrowsError(try renameFile(a, to: "b"))
        XCTAssertThrowsError(try renameFile(a, to: "x/y"))
        XCTAssertThrowsError(try renameFile(a, to: "  "))
        XCTAssertEqual(try renameFile(a, to: "A").lastPathComponent, "A.mp3")
        let c = try renameFile(folder.appendingPathComponent("A.mp3"), to: "New Song.mp3")
        XCTAssertEqual(c.lastPathComponent, "New Song.mp3")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["New Song.mp3", "b.mp3"])
    }
}
