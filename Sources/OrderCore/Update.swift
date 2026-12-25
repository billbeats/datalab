import CryptoKit
import Foundation

/// The newest DataLab there is, as the signed latest.json beside each release says.
public struct Update: Codable, Equatable, Sendable {
    public enum Problem: Error { case signature, checksum }
    public var version: String
    /// The zipped app, next to latest.json.
    public var file: String
    public var sha256: String
    public var macos: String
    public var notes: String

    /// The public half of the key in tools/sign_update.swift.
    public static let key = "de049325236b2a226f6a5e1f2a220c01fc7715f6da9ec0ba0fd56676db7dd70f"

    /// Reads latest.json, and refuses one that was not signed with DataLab's key.
    public static func read(_ data: Data, signature: Data, key: String = key) throws -> Update {
        guard let raw = bytes(key), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let signed = bytes(String(decoding: signature, as: UTF8.self)), key.isValidSignature(signed, for: data) else { throw Problem.signature }
        return try JSONDecoder().decode(Update.self, from: data)
    }

    public func isNewer(than current: String) -> Bool { Self.compare(version, current) > 0 }
    public func runs(on system: OperatingSystemVersion) -> Bool {
        Self.compare(macos, "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)") <= 0
    }
    public func check(_ download: Data) throws {
        guard SHA256.hash(data: download).map({ String(format: "%02x", $0) }).joined() == sha256.lowercased() else { throw Problem.checksum }
    }

    /// 1.10 is newer than 1.9, and 1.2 is the same as 1.2.0.
    static func compare(_ a: String, _ b: String) -> Int {
        let a = a.split(separator: ".").map { Int($0) ?? 0 }, b = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    private static func bytes(_ hex: String) -> Data? {
        let hex = Array(hex.trimmingCharacters(in: .whitespacesAndNewlines))
        guard hex.count % 2 == 0 else { return nil }
        var data = Data()
        for i in stride(from: 0, to: hex.count, by: 2) {
            guard let byte = UInt8(String(hex[i...i + 1]), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }
}
