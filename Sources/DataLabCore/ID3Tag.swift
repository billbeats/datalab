import Foundation

public enum TagError: LocalizedError {
    case damaged, notMP3, unsupported, tooBig, unfinished
    public var errorDescription: String? {
        switch self {
        case .damaged: return "This file's existing info is damaged, so it was left alone."
        case .notMP3: return "This file is not really an MP3, so its info can't be edited."
        case .unsupported: return "This file's info is in a format DataLab can't edit."
        case .tooBig: return "The picture is too big to store in this file."
        case .unfinished: return "This WAV's size doesn't add up, so it was left alone."
        }
    }
}

public enum TagField: String, CaseIterable, Sendable {
    case title = "TIT2", artist = "TPE1", album = "TALB", albumArtist = "TPE2"
    case track = "TRCK", disc = "TPOS", year = "TYER", genre = "TCON"
    case composer = "TCOM", publisher = "TPUB", bpm = "TBPM", isrc = "TSRC", copyright = "TCOP"
    case comment = "COMM", lyrics = "USLT", key = "TKEY"
}

/// Reads and changes the ID3v2 tag at the front of an MP3. Frames that are not edited are kept byte for byte.
public struct ID3Tag {
    struct Frame { var id: String; var flags: UInt16; var body: Data }

    /// 3 or 4. A 2.2 tag is upgraded to 2.3.
    private(set) var version: UInt8 = 3
    private(set) var frames: [Frame] = []
    /// Where the audio starts in the file.
    private(set) var audioStart = 0

    public init() {}
    public var isEmpty: Bool { frames.isEmpty }

    /// Puts these values in the fields that are still empty.
    public mutating func fillEmpty(_ values: [TagField: String]) {
        for (field, value) in values where self[field].isEmpty { self[field] = value }
    }

    public init(url: URL) throws { try self.init(data: Data(contentsOf: url, options: .mappedIfSafe)) }

    /// `alone` is for a tag stored by itself, with no audio after it.
    public init(data: Data, alone: Bool = false) throws {
        let bytes = [UInt8](data.prefix(10))
        if bytes.count == 10, bytes[0...2] == [0x49, 0x44, 0x33] {
            guard (2...4).contains(bytes[3]) else { throw TagError.unsupported }
            guard bytes[6...9].allSatisfy({ $0 < 128 }) else { throw TagError.damaged }
            let size = Self.synchsafe(bytes[6...9]), flags = bytes[5]
            guard 10 + size <= data.count else { throw TagError.damaged }
            audioStart = 10 + size + (bytes[3] == 4 && flags & 0x10 != 0 ? 10 : 0)
            var body = [UInt8](data[(data.startIndex + 10)..<(data.startIndex + 10 + size)])
            let unsync = flags & 0x80 != 0
            if unsync && bytes[3] < 4 { body = Self.resync(body) }
            if bytes[3] == 2 {
                guard flags & 0x40 == 0 else { throw TagError.unsupported }
                try parseOld(body)
            } else {
                version = bytes[3]
                try parse(body, extended: flags & 0x40 != 0, unsync: unsync)
            }
        }
        if alone { return }
        guard audioStart < data.count else { throw TagError.damaged }
        let head = [UInt8](data.dropFirst(audioStart).prefix(4))
        if head == Array("RIFF".utf8) || head == Array("fLaC".utf8) { throw TagError.notMP3 }
        // A second tag straight after the first would hide or undo an edit.
        if head.starts(with: Array("ID3".utf8)) { throw TagError.unsupported }
    }

    // MARK: Parsing

    static func synchsafe(_ b: ArraySlice<UInt8>) -> Int { b.reduce(0) { $0 << 7 | Int($1 & 0x7f) } }
    static func plain(_ b: ArraySlice<UInt8>) -> Int { b.reduce(0) { $0 << 8 | Int($1) } }

    /// Undoes "unsynchronisation": FF 00 becomes FF.
    static func resync(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            out.append(b[i])
            i += b[i] == 0xff && i + 1 < b.count && b[i + 1] == 0 ? 2 : 1
        }
        return out
    }

    private static func isID(_ b: ArraySlice<UInt8>) -> Bool {
        b.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5a).contains($0) }
    }

    private mutating func parse(_ b: [UInt8], extended: Bool, unsync: Bool) throws {
        var i = 0
        if extended {
            guard b.count >= 4 else { throw TagError.damaged }
            i = version == 4 ? Self.synchsafe(b[0..<4]) : Self.plain(b[0..<4]) + 4
        }
        func fits(_ end: Int) -> Bool {
            end == b.count || (end < b.count && b[end] == 0) || (end + 4 <= b.count && Self.isID(b[end..<end + 4]))
        }
        while i < b.count, b[i] != 0 {
            guard i + 10 <= b.count, Self.isID(b[i..<i + 4]) else { throw TagError.damaged }
            let raw = b[i + 4..<i + 8]
            var size = Self.plain(raw)
            if version == 4 {
                // Some old iTunes versions wrote plain sizes in 2.4 tags; believe whichever leads to a real frame.
                let safe = Self.synchsafe(raw)
                if raw.allSatisfy({ $0 < 128 }), fits(i + 10 + safe) || !fits(i + 10 + size) { size = safe }
            }
            guard i + 10 + size <= b.count else { throw TagError.damaged }
            var flags = UInt16(b[i + 8]) << 8 | UInt16(b[i + 9])
            var body = Array(b[i + 10..<i + 10 + size])
            if version == 4, unsync || flags & 0x02 != 0 {
                body = Self.resync(body)
                flags &= ~0x02
            }
            frames.append(Frame(id: String(decoding: b[i..<i + 4], as: UTF8.self), flags: flags, body: Data(body)))
            i += 10 + size
        }
        guard i >= b.count || b[i...].allSatisfy({ $0 == 0 }) else { throw TagError.damaged }
    }

    private mutating func parseOld(_ b: [UInt8]) throws {
        var i = 0
        while i < b.count, b[i] != 0 {
            guard i + 6 <= b.count, Self.isID(b[i..<i + 3]) else { throw TagError.damaged }
            let id = String(decoding: b[i..<i + 3], as: UTF8.self), size = Self.plain(b[i + 3..<i + 6])
            guard i + 6 + size <= b.count else { throw TagError.damaged }
            var body = Array(b[i + 6..<i + 6 + size])
            // Never lose something silently: a frame with no newer name stops the edit.
            guard let new = Self.newNames[id] else { throw TagError.unsupported }
            if id == "PIC" {
                guard body.count > 5 else { throw TagError.damaged }
                let type = String(decoding: body[1..<4], as: UTF8.self) == "PNG" ? "image/png" : "image/jpeg"
                body = [body[0]] + Array(type.utf8) + [0] + body[4...]
            }
            frames.append(Frame(id: new, flags: 0, body: Data(body)))
            i += 6 + size
        }
        guard i >= b.count || b[i...].allSatisfy({ $0 == 0 }) else { throw TagError.damaged }
    }

    private static let newNames: [String: String] = {
        let pairs = """
        BUF RBUF CNT PCNT COM COMM ETC ETCO GEO GEOB IPL IPLS LNK LINK MCI MCDI MLL MLLT PIC APIC POP POPM REV RVRB \
        SLT SYLT STC SYTC TAL TALB TBP TBPM TCM TCOM TCO TCON TCP TCMP TCR TCOP TDA TDAT TDY TDLY TEN TENC TFT TFLT \
        TIM TIME TKE TKEY TLA TLAN TLE TLEN TMT TMED TOA TOPE TOF TOFN TOL TOLY TOR TORY TOT TOAL TP1 TPE1 TP2 TPE2 \
        TP3 TPE3 TP4 TPE4 TPA TPOS TPB TPUB TRC TSRC TRD TRDA TRK TRCK TSI TSIZ TS2 TSO2 TSA TSOA TSC TSOC TSP TSOP \
        TST TSOT TSS TSSE TT1 TIT1 TT2 TIT2 TT3 TIT3 TXT TEXT TXX TXXX TYE TYER UFI UFID ULT USLT WAF WOAF WAR WOAR \
        WAS WOAS WCM WCOM WCP WCOP WPB WPUB WXX WXXX
        """.split(separator: " ").map(String.init)
        return Dictionary(uniqueKeysWithValues: stride(from: 0, to: pairs.count, by: 2).map { (pairs[$0], pairs[$0 + 1]) })
    }()

    // MARK: Text

    /// A frame's content, or nil when it is compressed or encrypted.
    private func content(_ frame: Frame) -> [UInt8]? {
        let locked: UInt16 = version == 4 ? 0x0c : 0xc0
        guard frame.flags & locked == 0 else { return nil }
        var body = [UInt8](frame.body)
        if frame.flags & (version == 4 ? 0x40 : 0x20) != 0 { body = Array(body.dropFirst()) } // group byte
        if version == 4, frame.flags & 0x01 != 0 { body = Array(body.dropFirst(4)) } // length
        return body
    }

    private static func decode(_ b: ArraySlice<UInt8>, _ encoding: UInt8) -> String {
        let text: String?
        switch encoding {
        case 0: text = String(bytes: b, encoding: .isoLatin1)
        case 1: text = String(bytes: b, encoding: .utf16)
        case 2: text = String(bytes: b, encoding: .utf16BigEndian)
        default: text = String(decoding: b, as: UTF8.self)
        }
        return (text ?? "").replacingOccurrences(of: "\u{feff}", with: "")
    }

    private func encode(_ text: String, _ encoding: UInt8) -> Data {
        switch encoding {
        case 0: return text.data(using: .isoLatin1)!
        case 1: return Data([0xff, 0xfe]) + text.data(using: .utf16LittleEndian)!
        default: return Data(text.utf8)
        }
    }

    private func bestEncoding(_ texts: String...) -> UInt8 {
        texts.allSatisfy { $0.canBeConverted(to: .isoLatin1) } ? 0 : (version == 4 ? 3 : 1)
    }

    /// Splits at the first terminator: one zero byte, or two on an even boundary for UTF-16.
    private static func split(_ b: ArraySlice<UInt8>, _ encoding: UInt8) -> (ArraySlice<UInt8>, ArraySlice<UInt8>)? {
        if encoding == 0 || encoding == 3 {
            guard let end = b.firstIndex(of: 0) else { return nil }
            return (b[..<end], b[(end + 1)...])
        }
        var i = b.startIndex
        while i + 1 < b.endIndex {
            if b[i] == 0 && b[i + 1] == 0 { return (b[..<i], b[(i + 2)...]) }
            i += 2
        }
        return nil
    }

    /// Language, description and text of a comment or lyrics frame.
    private func note(_ frame: Frame) -> (language: [UInt8], description: String, text: String)? {
        guard let b = content(frame), b.count >= 4, let (description, text) = Self.split(b[4...], b[0]) else { return nil }
        return (Array(b[1...3]), Self.decode(description, b[0]),
                Self.decode(text, b[0]).trimmingCharacters(in: ["\0"]))
    }

    private func noteIndex(_ field: TagField) -> Int? {
        let all = frames.indices.filter { frames[$0].id == field.rawValue && note(frames[$0]) != nil }
        return all.first { note(frames[$0])!.description.isEmpty }
            ?? all.first { !note(frames[$0])!.description.hasPrefix("iTun") }
    }

    private func ids(_ field: TagField) -> [String] {
        field == .year ? (version == 4 ? ["TDRC", "TYER"] : ["TYER", "TDRC"]) : [field.rawValue]
    }

    public subscript(field: TagField) -> String {
        get {
            if field == .comment || field == .lyrics {
                return noteIndex(field).flatMap { note(frames[$0])?.text } ?? ""
            }
            for id in ids(field) {
                guard let frame = frames.first(where: { $0.id == id }), let b = content(frame), let encoding = b.first else { continue }
                let text = Self.decode(b[1...], encoding).split(separator: "\0").joined(separator: " / ")
                return field == .genre ? Self.genreName(text) : text
            }
            return ""
        }
        set {
            guard newValue != self[field] else { return }
            if field == .comment || field == .lyrics {
                let index = noteIndex(field)
                let old = index.flatMap { note(frames[$0]) }
                let language = old?.language ?? Array("eng".utf8), description = old?.description ?? ""
                let e = bestEncoding(newValue, description)
                let end = Data(count: e == 1 ? 2 : 1)
                let frame = Frame(id: field.rawValue, flags: 0,
                                  body: Data([e]) + language + encode(description, e) + end + encode(newValue, e))
                replace(index.map { [$0] } ?? [], with: newValue.isEmpty ? nil : frame)
            } else {
                let names = ids(field) + (field == .year ? ["TDAT", "TIME"] : [])
                let e = bestEncoding(newValue)
                replace(frames.indices.filter { names.contains(frames[$0].id) },
                        with: newValue.isEmpty ? nil : Frame(id: names[0], flags: 0, body: Data([e]) + encode(newValue, e)))
            }
        }
    }

    private mutating func replace(_ old: [Int], with new: Frame?) {
        let spot = old.first ?? frames.count
        for i in old.reversed() { frames.remove(at: i) }
        if let new { frames.insert(new, at: spot) }
    }

    // MARK: Cover picture

    private func picture(_ frame: Frame) -> (type: UInt8, data: Data)? {
        guard frame.id == "APIC", let b = content(frame), b.count > 4,
              let mimeEnd = b[1...].firstIndex(of: 0), mimeEnd + 2 < b.count,
              let (_, image) = Self.split(b[(mimeEnd + 2)...], b[0]) else { return nil }
        return (b[mimeEnd + 1], Data(image))
    }

    private var pictureIndex: Int? {
        frames.firstIndex { picture($0)?.type == 3 } ?? frames.firstIndex { picture($0) != nil }
    }

    /// Front cover as JPEG or PNG data.
    public var cover: Data? {
        get { pictureIndex.flatMap { picture(frames[$0])?.data } }
        set {
            guard newValue != cover else { return }
            let frame = newValue.map { image in
                let mime = image.starts(with: [0x89, 0x50]) ? "image/png" : "image/jpeg"
                return Frame(id: "APIC", flags: 0, body: Data([0]) + Data(mime.utf8) + Data([0, 3, 0]) + image)
            }
            replace(pictureIndex.map { [$0] } ?? [], with: frame)
        }
    }

    // MARK: Writing

    func serialized() throws -> Data {
        guard !frames.isEmpty else { return Data() }
        var body = Data()
        for frame in frames {
            let n = frame.body.count
            guard n < 1 << 28 else { throw TagError.tooBig }
            body += Data(frame.id.utf8)
            body += version == 4 ? Self.safe(n) : Data([24, 16, 8, 0].map { UInt8(n >> $0 & 255) })
            body += Data([UInt8(frame.flags >> 8), UInt8(frame.flags & 255)]) + frame.body
        }
        body += Data(count: 1024) // room for other apps to edit in place
        guard body.count < 1 << 28 else { throw TagError.tooBig }
        return Data("ID3".utf8) + Data([version, 0, 0]) + Self.safe(body.count) + body
    }

    private static func safe(_ n: Int) -> Data { Data([21, 14, 7, 0].map { UInt8(n >> $0 & 127) }) }

    /// Saves this tag into the MP3 it was read from. The new file is built beside the old one, checked,
    /// then swapped in, so a failure part way leaves the original as it was.
    public func write(to link: URL) throws {
        let url = link.resolvingSymlinksInPath()
        let old = try Data(contentsOf: url)
        let before = try ID3Tag(data: old)
        var audio = Data(old.dropFirst(before.audioStart))
        updateOldTag(&audio)
        let new = try serialized() + audio
        let check = try ID3Tag(data: new)
        guard check.matches(self),
              Data(new.dropFirst(check.audioStart)) == audio else { throw TagError.damaged }

        let files = FileManager.default
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: folder) }
        let temp = folder.appendingPathComponent(url.lastPathComponent)
        try new.write(to: temp)
        _ = try files.replaceItemAt(url, withItemAt: temp)
    }

    func matches(_ other: ID3Tag) -> Bool {
        TagField.allCases.allSatisfy { self[$0] == other[$0] } && cover == other.cover
    }

    /// Keeps the short 128 byte tag some files also carry at the very end in step.
    private func updateOldTag(_ audio: inout Data) {
        guard audio.count > 128, audio.suffix(128).starts(with: Array("TAG".utf8)) else { return }
        var tail = [UInt8](audio.suffix(128))
        func put(_ text: String, _ start: Int, _ length: Int) {
            let bytes = [UInt8](text.data(using: .isoLatin1, allowLossyConversion: true) ?? Data()).prefix(length)
            tail.replaceSubrange(start..<start + length, with: bytes + Array(repeating: 0, count: length - bytes.count))
        }
        put(self[.title], 3, 30); put(self[.artist], 33, 30); put(self[.album], 63, 30)
        put(String(self[.year].prefix(4)), 93, 4)
        put(self[.comment], 97, 28)
        tail[125] = 0
        tail[126] = UInt8(self[.track].prefix { $0.isNumber }) ?? 0
        tail[127] = Self.genres.firstIndex(of: self[.genre]).map(UInt8.init) ?? 255
        audio.replaceSubrange((audio.endIndex - 128)..<audio.endIndex, with: tail)
    }

    /// Turns "17" or "(17)" into "Rock".
    private static func genreName(_ text: String) -> String {
        let number = text.hasPrefix("(") && text.hasSuffix(")") ? String(text.dropFirst().dropLast()) : text
        return Int(number).flatMap { genres.indices.contains($0) ? genres[$0] : nil } ?? text
    }

    static let genres = """
    Blues,Classic Rock,Country,Dance,Disco,Funk,Grunge,Hip-Hop,Jazz,Metal,New Age,Oldies,Other,Pop,R&B,Rap,Reggae,Rock,\
    Techno,Industrial,Alternative,Ska,Death Metal,Pranks,Soundtrack,Euro-Techno,Ambient,Trip-Hop,Vocal,Jazz+Funk,Fusion,\
    Trance,Classical,Instrumental,Acid,House,Game,Sound Clip,Gospel,Noise,Alternative Rock,Bass,Soul,Punk,Space,\
    Meditative,Instrumental Pop,Instrumental Rock,Ethnic,Gothic,Darkwave,Techno-Industrial,Electronic,Pop-Folk,Eurodance,\
    Dream,Southern Rock,Comedy,Cult,Gangsta,Top 40,Christian Rap,Pop/Funk,Jungle,Native US,Cabaret,New Wave,Psychadelic,\
    Rave,Showtunes,Trailer,Lo-Fi,Tribal,Acid Punk,Acid Jazz,Polka,Retro,Musical,Rock & Roll,Hard Rock
    """.split(separator: ",").map(String.init)
}
