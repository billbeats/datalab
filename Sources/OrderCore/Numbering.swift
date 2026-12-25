import Foundation

/// A number found at the start of a song name.
public struct LeadingNumber: Equatable {
    /// The name without it.
    public let rest: String
    /// True when it looks like a track number rather than part of the title.
    public let isPlace: Bool
}

/// Finds a number at the front of a name. `all` is every name in the list, which helps with "10 Song":
/// that is a track number beside "01 Song", but not in a list without such names.
public func leadingNumber(_ name: String, among all: [String] = []) -> LeadingNumber? {
    guard let m = name.wholeMatch(of: #/(\d{1,3})(\s*[.)_\-–—]+\s*|\s+)(\S.*)/#) else { return nil }
    let digits = String(m.1), gap = String(m.2), rest = String(m.3)
    let spaced = gap.last!.isWhitespace, mark = gap.contains { !$0.isWhitespace }, zero = digits.hasPrefix("0")
    let isPlace: Bool
    if digits.count > 2 && !zero {
        isPlace = mark && spaced && Int(digits)! <= all.count      // "808 - Dreams" stays
    } else if mark && spaced {
        isPlace = true                                            // "3. Song", "3 - Song"
    } else if mark {
        let hyphen = gap.contains { "-–—".contains($0) }
        isPlace = rest.first!.isLetter && (!hyphen || zero)       // "3.Song", "03-Song", but not "2-Step" or "7.5"
    } else if zero {
        isPlace = true                                            // "03 Song"
    } else {
        let zeros = all.contains { $0.wholeMatch(of: #/0\d\s+\S.*/#) != nil }
        isPlace = zeros && digits.count == 2 && Int(digits)! <= all.count
    }
    return LeadingNumber(rest: rest, isPlace: isPlace)
}

/// "3. Tomorrow". `replace` overrides the guess about whether a number already there is an old place number.
public func numberedName(_ name: String, place: Int, among all: [String] = [], replace: Bool? = nil) -> String {
    let found = leadingNumber(name, among: all)
    let title = found.map { replace ?? $0.isPlace ? $0.rest : name } ?? name
    return "\(place). \(title)"
}

/// Renames many files as one step. Checks every target first, copes with files trading names, and puts
/// everything back if one fails. Never replaces a file that isn't part of the batch.
public func renameAll(_ moves: [(from: URL, to: URL)]) throws {
    let files = FileManager.default
    func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() }
    var waiting = moves.filter { $0.from.path != $0.to.path }
    let sources = Set(waiting.map { key($0.from) })
    var targets = Set<String>()
    for move in waiting {
        guard targets.insert(key(move.to)).inserted,
              sources.contains(key(move.to)) || !files.fileExists(atPath: move.to.path) else {
            throw RenameError.taken(move.to.lastPathComponent)
        }
        guard files.fileExists(atPath: move.from.path) else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: move.from.path]) }
    }
    var done: [(from: URL, to: URL)] = []
    func go(_ from: URL, _ to: URL) throws {
        try files.moveItem(at: from, to: to)
        done.append((from, to))
    }
    do {
        while !waiting.isEmpty {
            if let i = waiting.firstIndex(where: { key($0.from) == key($0.to) || !files.fileExists(atPath: $0.to.path) }) {
                let move = waiting.remove(at: i)
                try go(move.from, move.to)
            } else {
                // Only files trading places are left: step one of them aside.
                let aside = waiting[0].from.deletingLastPathComponent()
                    .appendingPathComponent("orderlab-\(UUID().uuidString)." + waiting[0].from.pathExtension)
                try go(waiting[0].from, aside)
                waiting[0].from = aside
            }
        }
    } catch {
        for move in done.reversed() { try? files.moveItem(at: move.to, to: move.from) }
        throw error
    }
}

/// The song title a file name stands for: the name without its place number.
public func titleFromName(_ name: String, among all: [String] = []) -> String {
    leadingNumber(name, among: all).flatMap { $0.isPlace ? $0.rest : nil } ?? name
}

/// How many songs go on side A for the two sides to be as even as possible.
public func balancedSplit(_ durations: [Double]) -> Int {
    let total = durations.reduce(0, +)
    var before = 0.0, best = 1, smallest = Double.infinity
    for (i, length) in durations.dropLast().enumerated() {
        before += length
        let gap = abs(total - 2 * before)
        if gap < smallest { smallest = gap; best = i + 1 }
    }
    return best
}

/// The track number for a place in the list. Keeps the "3/12" style when the file already uses it.
public func trackNumber(_ place: Int, of count: Int, was old: String) -> String {
    old.contains("/") ? "\(place)/\(count)" : "\(place)"
}
