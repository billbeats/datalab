import CryptoKit
import XCTest
@testable import DataLabCore

final class UpdateTests: XCTestCase {
    private func hex(_ data: some Sequence<UInt8>) -> String { data.map { String(format: "%02x", $0) }.joined() }

    func testOnlySignedUpdatesAreRead() throws {
        let mine = Curve25519.Signing.PrivateKey(), other = Curve25519.Signing.PrivateKey(), key = hex(mine.publicKey.rawRepresentation)
        let json = Data(#"{"version":"1.3","file":"DataLab-1.3.zip","sha256":"00","macos":"26.0","notes":"New"}"#.utf8)
        let good = Data(hex(try mine.signature(for: json)).utf8)
        XCTAssertEqual(try Update.read(json, signature: good + Data("\n".utf8), key: key).version, "1.3")
        XCTAssertThrowsError(try Update.read(json, signature: Data(hex(try other.signature(for: json)).utf8), key: key))
        XCTAssertThrowsError(try Update.read(json + Data(" ".utf8), signature: good, key: key))
        XCTAssertThrowsError(try Update.read(json, signature: Data("not found".utf8), key: key))
        XCTAssertThrowsError(try Update.read(json, signature: good))   // the app's own key
    }

    func testVersionsAndDownload() throws {
        var update = Update(version: "1.10", file: "", sha256: hex(SHA256.hash(data: Data("app".utf8))), macos: "26.1", notes: "")
        XCTAssertTrue(update.isNewer(than: "1.9"))
        XCTAssertFalse(update.isNewer(than: "1.10.0"))
        XCTAssertFalse(update.isNewer(than: "2.0"))
        XCTAssertTrue(update.runs(on: .init(majorVersion: 26, minorVersion: 1, patchVersion: 0)))
        XCTAssertFalse(update.runs(on: .init(majorVersion: 26, minorVersion: 0, patchVersion: 9)))
        XCTAssertNoThrow(try update.check(Data("app".utf8)))
        update.sha256 = "00"
        XCTAssertThrowsError(try update.check(Data("app".utf8)))
    }
}
