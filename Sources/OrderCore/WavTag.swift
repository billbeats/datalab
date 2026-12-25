import Foundation

/// Reads and writes song info for any file DataLab can tag.
public enum SongInfo {
    public static func canEdit(_ url: URL) -> Bool { ["mp3", "wav", "wave"].contains(url.pathExtension.lowercased()) }
    public static func isWAV(_ url: URL) -> Bool { ["wav", "wave"].contains(url.pathExtension.lowercased()) }

    public static func read(_ url: URL) throws -> ID3Tag {
        isWAV(url) ? try WavFile(url: url).tag() : try ID3Tag(url: url)
    }
    public static func write(_ tag: ID3Tag, to url: URL) throws {
        if isWAV(url) { try WavFile.write(tag, to: url) } else { try tag.write(to: url) }
    }
}

/// A WAV as its list of chunks. Info lives in two of them: "LIST INFO", the old plain text kind most software
/// reads, and "id3 ", which holds everything an MP3 tag can. All other chunks are carried over as they are.
struct WavFile {
    struct Chunk { let id: String; let body: Data }
    let chunks: [Chunk]

    static let infoNames: [(id: String, field: TagField)] = [
        ("INAM", .title), ("IART", .artist), ("IPRD", .album), ("ITRK", .track), ("ICRD", .year),
        ("IGNR", .genre), ("ICMT", .comment), ("ICOP", .copyright),
    ]

    init(url: URL) throws { try self.init(data: Data(contentsOf: url, options: .mappedIfSafe)) }

    init(data: Data) throws {
        guard data.count >= 12, data.prefix(4) == Data("RIFF".utf8), data.dropFirst(8).prefix(4) == Data("WAVE".utf8) else {
            throw TagError.unsupported
        }
        // Allow one stray padding byte; anything else means the sizes can't be trusted.
        let end = 8 + Self.number(data, 4)
        guard abs(data.count - end) <= 1 else { throw TagError.unfinished }
        chunks = try Self.split(data, from: 12)
        guard chunks.filter({ $0.id == "data" }).count == 1, chunks.contains(where: { $0.id == "fmt " }) else {
            throw TagError.unfinished
        }
    }

    private static func number(_ d: Data, _ at: Int) -> Int {
        (0..<4).reduce(0) { $0 | Int(d[d.startIndex + at + $1]) << (8 * $1) }
    }
    private static func bytes(_ n: Int) -> Data { Data([0, 8, 16, 24].map { UInt8(n >> $0 & 255) }) }

    private static func split(_ data: Data, from: Int) throws -> [Chunk] {
        var out: [Chunk] = [], i = from
        while i + 8 <= data.count {
            let start = data.startIndex + i
            let name = data[start..<start + 4], size = number(data, i + 4)
            guard name.allSatisfy({ (0x20...0x7e).contains($0) }), i + 8 + size <= data.count else { throw TagError.unfinished }
            out.append(Chunk(id: String(decoding: name, as: UTF8.self), body: data[(start + 8)..<(start + 8 + size)]))
            i += 8 + size + size % 2
        }
        guard data.count - i <= 1 else { throw TagError.unfinished }
        return out
    }

    private static func isInfo(_ c: Chunk) -> Bool { c.id == "LIST" && c.body.prefix(4) == Data("INFO".utf8) }
    private static func isID3(_ c: Chunk) -> Bool { c.id.lowercased() == "id3 " }

    private func infoEntries() throws -> [Chunk] {
        try chunks.filter(Self.isInfo).flatMap { try Self.split($0.body, from: 4) }
    }

    func tag() throws -> ID3Tag {
        var tag = ID3Tag()
        if let chunk = chunks.first(where: Self.isID3), !chunk.body.isEmpty { tag = try ID3Tag(data: chunk.body, alone: true) }
        for entry in try infoEntries() {
            guard let field = Self.infoNames.first(where: { $0.id == entry.id })?.field, tag[field].isEmpty else { continue }
            let raw = entry.body.prefix { $0 != 0 }
            tag[field] = (String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1) ?? "")
                .trimmingCharacters(in: .whitespaces)
        }
        return tag
    }

    private static func pack(_ id: String, _ body: Data) -> Data {
        Data(id.utf8) + bytes(body.count) + body + Data(count: body.count % 2)
    }

    /// The new file is built beside the old one, checked, then swapped in.
    static func write(_ tag: ID3Tag, to link: URL) throws {
        let url = link.resolvingSymlinksInPath()
        let old = try WavFile(url: url)
        let kept = old.chunks.filter { !isInfo($0) && !isID3($0) }

        var info = Data()
        for (id, field) in infoNames where !tag[field].isEmpty { info += pack(id, Data(tag[field].utf8) + [0]) }
        for entry in try old.infoEntries() where !infoNames.contains(where: { $0.id == entry.id }) { info += pack(entry.id, entry.body) }
        var extra = Data()
        if !info.isEmpty { extra += pack("LIST", Data("INFO".utf8) + info) }
        let id3 = try tag.serialized()
        if !id3.isEmpty { extra += pack("id3 ", id3) }

        let total = 4 + kept.reduce(0) { $0 + 8 + $1.body.count + $1.body.count % 2 } + extra.count
        guard total < 1 << 32 else { throw TagError.tooBig }

        let files = FileManager.default
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: folder) }
        let temp = folder.appendingPathComponent(url.lastPathComponent)
        guard files.createFile(atPath: temp.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo: temp)
        try out.write(contentsOf: Data("RIFF".utf8) + bytes(total) + Data("WAVE".utf8))
        for chunk in kept {
            try out.write(contentsOf: Data(chunk.id.utf8) + bytes(chunk.body.count))
            try out.write(contentsOf: chunk.body)
            if chunk.body.count % 2 == 1 { try out.write(contentsOf: Data([0])) }
        }
        try out.write(contentsOf: extra)
        try out.close()

        let check = try WavFile(url: temp)
        let same = check.chunks.filter { !isInfo($0) && !isID3($0) }
        guard same.count == kept.count, zip(same, kept).allSatisfy({ $0.id == $1.id && $0.body == $1.body }),
              try check.tag().matches(tag) else { throw TagError.damaged }
        _ = try files.replaceItemAt(url, withItemAt: temp)
    }
}
