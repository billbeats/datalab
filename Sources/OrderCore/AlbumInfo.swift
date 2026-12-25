import Foundation

/// The info that is usually the same on every song of a project.
public struct AlbumInfo {
    /// Title, track, BPM, key, ISRC, composer and lyrics are left out because they belong to one song. The title is passed to `write` separately.
    public static let fields: [TagField] = [.artist, .album, .albumArtist, .year, .disc, .genre, .publisher, .copyright, .comment]

    /// What all the songs already agree on. Anything they differ on is empty here and listed in `mixed`.
    public private(set) var shared = ID3Tag()
    public private(set) var mixed: Set<TagField> = []
    public private(set) var mixedCover = false

    public init(_ tags: [ID3Tag]) {
        guard let first = tags.first else { return }
        for field in Self.fields {
            if tags.allSatisfy({ $0[field] == first[field] }) { shared[field] = first[field] } else { mixed.insert(field) }
        }
        if tags.allSatisfy({ $0.cover == first.cover }) { shared.cover = first.cover } else { mixedCover = true }
    }

    public func changes(in edited: ID3Tag) -> [TagField] { Self.fields.filter { edited[$0] != shared[$0] } }
    public func hasChanges(in edited: ID3Tag) -> Bool { !changes(in: edited).isEmpty || edited.cover != shared.cover }

    /// Changes one field in a file and leaves the rest alone. Does nothing when the file already says so.
    public static func set(_ field: TagField, to value: String, in url: URL) throws {
        var tag = try SongInfo.read(url)
        // A file with the full date keeps it when the year is the same.
        guard tag[field] != value, !(field == .year && value.count == 4 && tag[.year].hasPrefix(value)) else { return }
        tag[field] = value
        try SongInfo.write(tag, to: url)
    }

    /// Changes the cover in a file and leaves the rest alone.
    public static func setCover(_ cover: Data, in url: URL) throws {
        var tag = try SongInfo.read(url)
        guard tag.cover != cover else { return }
        tag.cover = cover
        try SongInfo.write(tag, to: url)
    }

    /// `fill` goes only into fields the file has empty. Otherwise writes only what was changed; everything else in the file stays as it is.
    public func write(_ edited: ID3Tag, title: String? = nil, track: String? = nil, fill: [TagField: String] = [:], to url: URL) throws {
        var tag = try SongInfo.read(url)
        let old = tag
        for field in changes(in: edited) { tag[field] = edited[field] }
        if let title { tag[.title] = title }
        if let track { tag[.track] = track }
        tag.fillEmpty(fill)
        if edited.cover != shared.cover { tag.cover = edited.cover }
        if !tag.matches(old) { try SongInfo.write(tag, to: url) }
    }
}
