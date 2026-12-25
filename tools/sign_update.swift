// Signs DataLab's update files. The private key stays out of this folder, in ~/Developer/.signing.
//   swift tools/sign_update.swift keygen KEYFILE        makes the key once and prints the public half
//   swift tools/sign_update.swift sign KEYFILE FILE     writes FILE.sig
import CryptoKit
import Foundation

let args = CommandLine.arguments
func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
func stop(_ why: String) -> Never { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }

switch args.count > 2 ? args[1] : "" {
case "keygen":
    let key = Curve25519.Signing.PrivateKey()
    // Never replaces a key: installed copies only trust the one they were built with.
    guard !FileManager.default.fileExists(atPath: args[2]),
          FileManager.default.createFile(atPath: args[2], contents: Data(key.rawRepresentation.base64EncodedString().utf8), attributes: [.posixPermissions: 0o600])
    else { stop("There is already a key at \(args[2])") }
    print(hex(key.publicKey.rawRepresentation))
case "sign" where args.count > 3:
    guard let text = try? String(contentsOfFile: args[2], encoding: .utf8), let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { stop("Can't read the key") }
    let signature = try key.signature(for: Data(contentsOf: URL(fileURLWithPath: args[3])))
    try Data(hex(signature).utf8).write(to: URL(fileURLWithPath: args[3] + ".sig"))
default: stop("keygen KEYFILE, or sign KEYFILE FILE")
}
