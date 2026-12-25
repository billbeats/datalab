import Foundation

public enum RenameError: LocalizedError {
    case empty, badCharacter, taken(String)
    public var errorDescription: String? {
        switch self {
        case .empty: return "The file name can't be empty."
        case .badCharacter: return "A file name can't start with a dot or contain / or :."
        case .taken(let name): return "There is already a file called \(name) in that folder."
        }
    }
}

/// Renames a file in its folder, keeping its extension. Never replaces another file. Returns the new location.
public func renameFile(_ url: URL, to typed: String) throws -> URL {
    let ext = url.pathExtension
    var name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    if !ext.isEmpty, name.lowercased().hasSuffix("." + ext.lowercased()) { name = String(name.dropLast(ext.count + 1)) }
    guard !name.isEmpty else { throw RenameError.empty }
    guard !name.hasPrefix("."), !name.contains(where: { "/:\0\n".contains($0) }) else { throw RenameError.badCharacter }
    let full = ext.isEmpty ? name : name + "." + ext
    guard full != url.lastPathComponent else { return url }
    let target = url.deletingLastPathComponent().appendingPathComponent(full)
    let onlyCase = full.lowercased() == url.lastPathComponent.lowercased()
    if !onlyCase, FileManager.default.fileExists(atPath: target.path) { throw RenameError.taken(full) }
    try FileManager.default.moveItem(at: url, to: target)
    return target
}
