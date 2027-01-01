import AppKit
import CryptoKit
import Observation
import DataLabCore

struct Song: Identifiable, Equatable {
    let id = UUID()
    var url: URL
    var analysis: SongAnalysis?
    /// The seconds between the trim handles. The rest is left out of the readings, never out of the file or the playback.
    var trim: ClosedRange<Double>?
    /// A skit or the like: it plays as usual, but the album average and the middle of the list leave it out.
    var skit = false
    /// The tempo and key worked out from the sound.
    var heard: TempoKey?
    /// The sound has been checked, whether or not a tempo or key was found.
    var listened = false
    /// Boxes emptied by hand, which are not filled in again.
    var leftEmpty: Set<TagField> = []
    /// The tempo and key to fill in when the file has none.
    var fill: [TagField: String] {
        var values: [TagField: String] = [:]
        if savedBPM.isEmpty, let bpm = heard?.bpm { values[.bpm] = TempoKey.text(bpm) }
        if savedKey.isEmpty, let key = heard?.key { values[.key] = key }
        return values.filter { !leftEmpty.contains($0.key) }
    }
    /// The tempo and key stored in the file, empty when there are none.
    var savedBPM = "", savedKey = ""
    /// The artist and album stored in the file; nil until it is read, or when its info can't be edited.
    var savedNames: [TagField: String]?
    /// The track number stored in the file; nil until it is read.
    var savedTrack: String?
    /// A track number typed by hand. It holds until songs are moved.
    var ownTrack: String?
    /// Which picture in `covers` the file holds; nil when it has none.
    var cover: SHA256Digest?
    /// Set when the person says whether the number at the front of the name is an old place number.
    var replaceNumber: Bool?
    /// A title typed by hand. Without one, the title is the file name.
    var ownTitle: String?
    var name: String { url.deletingPathExtension().lastPathComponent }
    static func == (a: Song, b: Song) -> Bool { a.id == b.id && a.url == b.url && a.skit == b.skit && a.replaceNumber == b.replaceNumber && a.heard == b.heard && a.savedBPM == b.savedBPM && a.savedKey == b.savedKey && a.leftEmpty == b.leftEmpty && a.savedNames == b.savedNames && (a.analysis == nil) == (b.analysis == nil) && a.trim == b.trim && a.analysis?.mix == b.analysis?.mix }
}

@MainActor @Observable
final class Model {
    static let types: Set<String> = ["mp3", "wav", "wave", "aif", "aiff", "m4a", "flac"]

    private(set) var songs: [Song] = []
    var selection: Set<UUID> = []
    var notice: String?
    /// The song whose name and info are being edited.
    var editing: Song?
    var albumInfo = false
    var numbering = false
    var exporting = false
    @ObservationIgnored let teaser = TeaserDraft()
    /// Shows how the songs measure up against each other in place of the song list.
    var comparing = false
    /// Shows everything about the picked song in place of the meters.
    var detail = false
    var detailWidth = 560.0
    /// Shows the album cover large.
    var showingCover = false
    /// The song in the detail: the picked one, or else the one playing.
    var shownSong: Song? {
        songs.first { selection.count == 1 ? selection.contains($0.id) : $0.id == currentID } ?? songs.first
    }
    /// The song whose trim is open. The detail stays on it when the next song starts by itself.
    var trimming: UUID?
    /// Goes up each time the playhead picks a song, so the list can scroll to it.
    private(set) var follows = 0
    var busy: Bool { typing || editing != nil || albumInfo || numbering || exporting }
    /// Moves that put the files back to their names from before the last numbering.
    private(set) var undoNumbering: [(from: URL, to: URL)] = []

    // Playback, copied from the player. Each is only written when it changes.
    private(set) var currentID: UUID?
    private(set) var isPlaying = false
    /// Where the playhead is. The lines that move across a wave get it directly.
    @ObservationIgnored private(set) var position = 0.0 {
        didSet { for line in lines.allObjects { line.show(position) } }
    }
    /// The same in steps of a fifth of a second, for clocks and slow lines.
    private(set) var seconds = 0.0
    /// The levels in words, a few times a second. The moving bars get theirs directly.
    private(set) var momentary = silenceFloor
    private(set) var shortTerm = silenceFloor
    private(set) var loudest = silenceFloor

    @ObservationIgnored private(set) var player: Player!
    @ObservationIgnored let lines = NSHashTable<WavePlayhead.Line>.weakObjects()
    @ObservationIgnored let bars = NSHashTable<LevelBars.Bars>.weakObjects()
    @ObservationIgnored private var play = PlayState()
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var visible = true
    @ObservationIgnored private var jump = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var reported: Set<UUID> = []
    @ObservationIgnored private let work: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init() {
        player = Player { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.watch() } }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookVisible() }
        }
    }

    /// Slows everything down while the window is covered, minimized or hidden.
    private func lookVisible() {
        // For measuring how much power the meters take in a window behind others.
        let now = NSApp.occlusionState.contains(.visible) || ProcessInfo.processInfo.environment["DATALAB_SHOWN"] != nil
        guard now != visible else { return }
        visible = now
        player.setVisible(now)
        if timer != nil { timer?.invalidate(); timer = nil; watch() }
    }

    /// Follows the player until it is still.
    private func watch() {
        if timer == nil {
            let new = Timer(timeInterval: visible ? 1.0 / 30 : 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            new.tolerance = visible ? 0.005 : 0.1
            RunLoop.main.add(new, forMode: .common)
            timer = new
        }
        turn = 0
        refresh()
    }

    private func refresh() {
        var now = player.snapshot
        // Until the player reaches a new spot, keep showing that spot and not the old one.
        if now.jump < jump { now.songID = play.songID; now.seconds = play.seconds }
        play = now
        if now.idle { timer?.invalidate(); timer = nil }
        for bar in bars.allObjects { bar.show(now.peakL, now.peakR) }
        // Each is only written when it changes, since that is what makes views draw.
        if turn % 2 == 0 || now.idle || !visible, position != now.seconds { position = now.seconds }
        let clock = (now.seconds * 5).rounded(.down) / 5
        if seconds != clock { seconds = clock }
        if turn % 5 == 0 || now.idle || !visible {
            func tenth(_ value: Double) -> Double { (value * 10).rounded() / 10 }
            if momentary != tenth(now.momentary) { momentary = tenth(now.momentary) }
            if shortTerm != tenth(now.shortTerm) { shortTerm = tenth(now.shortTerm) }
            if loudest != tenth(max(now.peakL, now.peakR)) { loudest = tenth(max(now.peakL, now.peakR)) }
        }
        turn += 1
        if currentID != now.songID {
            currentID = now.songID
            // Several picked songs, or an open trim, are someone's work in progress, so they are left alone.
            if let id = now.songID, selection.count < 2, trimming == nil || shownSong?.id != trimming { follow(id) }
        }
        if isPlaying != now.isPlaying { isPlaying = now.isPlaying }
        for id in now.failed where reported.insert(id).inserted {
            if let song = songs.first(where: { $0.id == id }) { notice = "Could not play \(song.name)." }
        }
    }

    // MARK: The list

    func add(_ urls: [URL], at index: Int? = nil) {
        var files: [URL] = []
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                files += (try? FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            } else {
                files.append(url)
            }
        }
        let good = files.filter { Self.types.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        notice = good.isEmpty && !urls.isEmpty ? "Only audio files can go in here (MP3 or WAV)." : nil
        let new = good.map { Song(url: $0) }
        songs.insert(contentsOf: new, at: min(index ?? songs.count, songs.count))
        orderChanged()
        for song in new { measure(song) }
        for song in new { listen(song) }
        readSaved()
    }

    /// Works out tempo and key, after all the loudness readings are in.
    private func listen(_ song: Song) {
        let job = BlockOperation {
            let heard = try? detectTempoKey(song.url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let i = self.songs.firstIndex(where: { $0.id == song.id }) else { return }
                    if heard == nil, self.songs[i].url != song.url { return self.listen(self.songs[i]) } // renamed before it was read
                    self.songs[i].heard = heard
                    self.songs[i].listened = true
                    // Reading the songs leaves a lot of used memory lying around. This hands it back to the Mac.
                    if !self.listening { DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { malloc_zone_pressure_relief(nil, 0) } }
                }
            }
        }
        job.queuePriority = .low
        work.addOperation(job)
    }

    var listening: Bool { songs.contains { !$0.listened } }
    /// Waits until every song's tempo and key are in, so none are missed by a save or export.
    func finishListening() async {
        while listening, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
    }
    func fill(_ id: UUID) -> [TagField: String] { songs.first { $0.id == id }?.fill ?? [:] }
    /// Remembers which of the tempo and key boxes were emptied by hand.
    func setLeftEmpty(_ url: URL, _ fields: Set<TagField>) {
        for i in songs.indices where songs[i].url == url { songs[i].leftEmpty = fields }
    }

    /// Reads the artist, album, tempo and key stored in every file.
    func readSaved() {
        reading += 1
        let turn = reading
        let urls = Set(songs.map(\.url).filter(SongInfo.canEdit))
        Task {
            let found = await Task.detached {
                // The same picture is usually in every song, so only one of each is kept.
                var tags: [URL: (tag: ID3Tag, cover: SHA256Digest?)] = [:], pictures: [SHA256Digest: Cover] = [:]
                for url in urls {
                    autoreleasepool {
                        guard var tag = try? SongInfo.read(url) else { return }
                        let key = tag.cover.map { SHA256.hash(data: $0) }
                        if let key, pictures[key] == nil, let data = tag.cover { pictures[key] = Cover(data) }
                        tag.cover = nil
                        tags[url] = (tag, key)
                    }
                }
                return (tags: tags, pictures: pictures)
            }.value
            guard turn == reading else { return } // a newer reading is on its way
            for i in songs.indices {
                guard let (tag, cover) = found.tags[songs[i].url] else { continue }
                if let cover, covers[cover] == nil { covers[cover] = found.pictures[cover] }
                songs[i].cover = cover
                songs[i].savedBPM = tag[.bpm]
                songs[i].savedKey = tag[.key]
                songs[i].savedTrack = tag[.track]
                songs[i].savedNames = [.artist: tag[.artist], .album: tag[.album], .genre: tag[.genre], .year: String(tag[.year].prefix(4))]
            }
            let used = Set(songs.compactMap(\.cover))
            covers = covers.filter { used.contains($0.key) }
        }
    }

    private func measure(_ song: Song) {
        work.addOperation {
            let result = Result { try analyze(song.url) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let i = self.songs.firstIndex(where: { $0.id == song.id }) else { return }
                    switch result {
                    case .success(let analysis): self.songs[i].analysis = analysis
                    case .failure where self.songs[i].url != song.url:
                        self.measure(self.songs[i]) // renamed before it was read
                    case .failure:
                        self.notice = "Could not read \(song.url.lastPathComponent), so it was left out."
                        self.remove([song.id])
                    }
                }
            }
        }
    }

    /// Leaves everything outside `part` out of the song's readings, or measures the whole song again when it is nil.
    func setTrim(_ id: UUID, _ part: ClosedRange<Double>?) {
        guard let i = songs.firstIndex(where: { $0.id == id }) else { return }
        songs[i].trim = part
        guard let part else { songs[i].analysis?.trimmed = nil; return }
        let url = songs[i].url
        let job = BlockOperation {
            let reading = try? measurePart(url, part)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let i = self.songs.firstIndex(where: { $0.id == id }), self.songs[i].trim == part else { return } // trimmed again since
                    if let reading { self.songs[i].analysis?.trimmed = reading }
                    else if self.songs[i].url != url { self.setTrim(id, part) } // renamed before it was read
                    else {
                        self.notice = "Could not read \(url.lastPathComponent) again, so the trim was taken off."
                        self.setTrim(id, nil)
                    }
                }
            }
        }
        job.queuePriority = .high
        work.addOperation(job)
    }

    func move(_ from: IndexSet, _ to: Int) {
        let before = songs.map(\.id)
        songs.move(fromOffsets: from, toOffset: to)
        guard songs.map(\.id) != before else { return }
        orderChanged()
        for i in songs.indices { songs[i].ownTrack = nil }
        // Wait for a pause in the moving, since each save rewrites whole files.
        movePause?.cancel()
        movePause = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { saveTracks() }
        }
    }

    /// Moves the selected songs one place up or down.
    func nudge(_ step: Int) {
        let picked = songs.indices.filter { selection.contains(songs[$0].id) }
        guard let first = picked.first, let last = picked.last else { return }
        if step < 0, first > 0 { move(IndexSet(picked), first - 1) }
        if step > 0, last < songs.count - 1 { move(IndexSet(picked), last + 2) }
    }

    /// Renames a song's file on disk. The same file can be in the list more than once.
    func rename(_ song: Song, to name: String) throws {
        let new = try renameFile(song.url, to: name)
        guard new != song.url else { return }
        moved([song.url: new])
        undoNumbering = []
    }

    private func moved(_ places: [URL: URL]) {
        for i in songs.indices {
            guard let new = places[songs[i].url] else { continue }
            songs[i].url = new
            songs[i].replaceNumber = nil
        }
        orderChanged()
    }

    // MARK: Place numbers

    /// The song's name with its place in the list at the front.
    func numbered(_ index: Int) -> String {
        numberedName(songs[index].name, place: index + 1, among: songs.map(\.name), replace: songs[index].replaceNumber)
    }

    func setReplaceNumber(_ id: UUID, _ on: Bool) {
        if let i = songs.firstIndex(where: { $0.id == id }) { songs[i].replaceNumber = on }
    }

    func numberFiles() throws {
        var moves: [(from: URL, to: URL)] = []
        for (i, song) in songs.enumerated() where !moves.contains(where: { $0.from == song.url }) {
            let ext = song.url.pathExtension
            moves.append((song.url, song.url.deletingLastPathComponent()
                .appendingPathComponent(numbered(i) + (ext.isEmpty ? "" : "." + ext))))
        }
        moves.removeAll { $0.from.lastPathComponent == $0.to.lastPathComponent }
        try renameAll(moves)
        moved(Dictionary(uniqueKeysWithValues: moves.map { ($0.from, $0.to) }))
        undoNumbering = moves.map { ($0.to, $0.from) }
    }

    func undoNumbers() {
        do {
            try renameAll(undoNumbering)
            moved(Dictionary(uniqueKeysWithValues: undoNumbering.map { ($0.from, $0.to) }))
            undoNumbering = []
        } catch { notice = "Could not undo: " + error.localizedDescription }
    }

    func editSelected() {
        if selection.count == 1, let id = selection.first { edit(id) }
    }
    func edit(_ id: UUID) {
        open { self.editing = self.songs.first { $0.id == id } }
    }

    func remove(_ ids: Set<UUID>) {
        songs.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        orderChanged()
    }

    private func orderChanged() { player.setOrder(songs.map { QueueItem(id: $0.id, url: $0.url) }) }

    // MARK: Loudness match

    /// The songs that count for the album: all but the skits.
    var counted: [Song] { songs.filter { !$0.skit } }
    private func allSkits(_ ids: Set<UUID>) -> Bool { !ids.isEmpty && songs.allSatisfy { $0.skit || !ids.contains($0.id) } }
    func skitTitle(_ ids: Set<UUID>) -> String { allSkits(ids) ? "Put Back in Album Average" : "Remove from Album Average" }
    /// Takes the songs out of the album average, or puts them back when all of them are out.
    func flipSkit(_ ids: Set<UUID>) {
        let skit = !allSkits(ids)
        for i in songs.indices where ids.contains(songs[i].id) { songs[i].skit = skit }
    }

    /// The middle loudness of the list; songs are compared with this.
    var typicalLUFS: Double? {
        let all = counted.compactMap { $0.analysis?.integrated }.sorted()
        guard all.count > 1 else { return nil }
        let mid = all.count / 2
        return all.count % 2 == 1 ? all[mid] : (all[mid - 1] + all[mid]) / 2
    }

    /// The loudness of the songs played as one album.
    var albumLUFS: Double? { gatedLoudness(counted.flatMap { $0.analysis?.reading.blocks ?? [] }) }
    var measuring: Bool { songs.contains { $0.analysis == nil } }
    var toneRange: [ClosedRange<Double>?] { DataLabCore.toneRange(counted.compactMap { $0.analysis?.mix }) }

    /// The middle of the list, for every reading. The song list's loudness figure uses the same middle.
    var middle: Mix? {
        let all = counted.compactMap { $0.analysis?.mix }
        return all.count > 1 ? middleMix(all) : nil
    }

    // MARK: Time and sides

    /// Splits the list into the two sides of a record or tape.
    var sides = false
    /// How many songs are on side A, when picked by hand.
    var pickedSplit: Int?
    var durations: [Double] { songs.map { $0.analysis?.duration ?? 0 } }
    var showsSides: Bool { sides && songs.count > 1 }
    /// Songs on side A.
    var split: Int { min(max(1, pickedSplit ?? balancedSplit(durations)), max(1, songs.count - 1)) }

    func label(_ index: Int) -> String {
        guard showsSides else { return "\(index + 1)" }
        return index < split ? "A\(index + 1)" : "B\(index - split + 1)"
    }

    // MARK: Artist and album at the top

    /// What is being typed at the top and is not saved yet.
    private var drafts: [TagField: String] = [:]
    /// A box at the top is being typed in, so Space and the arrow shortcuts belong to it.
    var typing = false
    @ObservationIgnored private var reading = 0
    private(set) var saving: Task<Void, Never>?

    private func names(_ field: TagField) -> Set<String> {
        Set(songs.compactMap { $0.savedNames?[field] }.filter { !$0.isEmpty })
    }
    /// The songs name more than one artist or album.
    func differs(_ field: TagField) -> Bool { names(field).count > 1 }
    private func shown(_ field: TagField) -> String { differs(field) ? "" : names(field).first ?? "" }
    func name(_ field: TagField) -> String { drafts[field] ?? shown(field) }
    func type(_ field: TagField, _ typed: String) {
        let text = field == .year ? String(typed.filter { $0.isASCII && $0.isNumber }.prefix(4)) : typed
        drafts[field] = text == shown(field) ? nil : text
    }
    func stopTyping() { drafts = [:] }

    /// Saves what was typed into every song. An emptied box goes back to what it was, so a slip can't wipe the songs.
    /// `everywhere` also gives an unchanged name to songs that have none.
    func commit(_ field: TagField, everywhere: Bool = false) {
        let typed = drafts.removeValue(forKey: field)
        let text = (typed ?? (everywhere ? shown(field) : "")).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, field != .year || text.count == 4, songs.contains(where: { $0.savedNames.map { $0[field] != text } ?? SongInfo.canEdit($0.url) }) else { return }
        for i in songs.indices where songs[i].savedNames != nil { songs[i].savedNames?[field] = text }
        save(field.label.lowercased()) { try AlbumInfo.set(field, to: text, in: $0) }
    }

    /// The list's own genres first, then common ones.
    var genres: [String] {
        let own = names(.genre).sorted()
        return own + ["Alternative", "Ambient", "Blues", "Boom Bap", "Classical", "Country", "Dance", "Disco", "Drill", "Drum & Bass", "Dubstep", "Electronic", "Folk", "Funk", "Gospel", "Hip-Hop", "House", "Indie", "Instrumental",
                      "Jazz", "Latin", "Lo-Fi", "Metal", "Nerdcore", "Pop", "Punk", "R&B", "Rap", "Reggae", "Rock", "Soul", "Soundtrack", "Spoken Word", "Synthwave", "Techno", "Trap", "Trip-Hop"].filter { !own.contains($0) }
    }

    private var covers: [SHA256Digest: Cover] = [:]
    var coversDiffer: Bool { Set(songs.compactMap(\.cover)).count > 1 }
    /// The cover the songs share.
    private var shared: Cover? { coversDiffer ? nil : songs.lazy.compactMap(\.cover).first.flatMap { covers[$0] } }
    /// Small, for the corner.
    var cover: NSImage? { shared?.small }
    /// Full size, for the large view. It is only unpacked while that is open.
    var largeCover: NSImage? { shared.flatMap { NSImage(data: $0.data) } }

    // MARK: Track numbers

    @ObservationIgnored private var movePause: Task<Void, Never>?

    /// The song's place in the list as a track number. A song by itself keeps the number it has.
    func track(_ id: UUID) -> String? {
        guard let song = songs.first(where: { $0.id == id }) else { return nil }
        if let own = song.ownTrack { return own }
        var files: [URL] = []
        for song in songs where !files.contains(song.url) { files.append(song.url) }
        guard files.count > 1, let place = files.firstIndex(of: song.url) else { return nil }
        return trackNumber(place + 1, of: files.count, was: song.savedTrack ?? "")
    }
    func setTrack(_ id: UUID, _ typed: String) {
        guard let i = songs.firstIndex(where: { $0.id == id }) else { return }
        let url = songs[i].url
        for j in songs.indices where songs[j].url == url { songs[j].ownTrack = nil }
        guard let track = track(id), track != typed else { return }
        for j in songs.indices where songs[j].url == url { songs[j].ownTrack = typed }
    }

    /// After songs have moved, corrects the numbers in the files that already have one.
    private func saveTracks() {
        movePause?.cancel()
        movePause = nil
        var changes: [URL: String] = [:]
        for i in songs.indices {
            guard let old = songs[i].savedTrack, !old.isEmpty, let new = track(songs[i].id), new != old else { continue }
            changes[songs[i].url] = new
        }
        guard !changes.isEmpty else { return }
        for i in songs.indices { if let new = changes[songs[i].url] { songs[i].savedTrack = new } }
        save("track number", in: Set(changes.keys)) { [changes] in try AlbumInfo.set(.track, to: changes[$0]!, in: $0) }
    }

    /// Puts a picture into every song.
    func setCover(_ url: URL) {
        guard let data = coverData(url), let image = Cover(data) else {
            notice = "That picture could not be read."
            return
        }
        let key = SHA256.hash(data: data)
        covers[key] = image
        for i in songs.indices where SongInfo.canEdit(songs[i].url) { songs[i].cover = key }
        save("cover") { try AlbumInfo.setCover(data, in: $0) }
    }

    /// Files are only renamed from sheets and Undo Numbering, which wait for saves, so `only` stays right.
    private func save(_ what: String, in only: Set<URL>? = nil, _ change: @escaping @Sendable (URL) throws -> Void) {
        let ids = Set(songs.map(\.id)), before = saving
        // One save at a time: each rewrites the whole file.
        let job = Task {
            await before?.value
            let urls = only ?? Set(songs.filter { ids.contains($0.id) }.map(\.url))
            let failed = await Task.detached {
                urls.filter { url in
                    do { try change(url); return false } catch { return true }
                }.map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            }.value
            if !failed.isEmpty { notice = "The \(what) could not be saved in " + failed.joined(separator: ", ") + "." }
        }
        saving = job
        Task {
            await job.value
            guard saving == job else { return }
            saving = nil
            readSaved()
        }
    }

    /// Opens a sheet once anything typed at the top is in the files.
    func open(_ show: @escaping () -> Void) {
        for field in [TagField.album, .artist, .genre, .year] { commit(field) }
        if movePause != nil { saveTracks() }
        guard saving != nil else { return show() }
        Task {
            while let saving { await saving.value; await Task.yield() }
            show()
        }
    }

    // MARK: Titles

    func fileTitle(_ name: String) -> String { titleFromName(name, among: songs.map(\.name)) }
    func title(_ song: Song) -> String {
        if let own = song.ownTitle { return own }
        if song.replaceNumber == false { return song.name }
        return fileTitle(song.name)
    }
    func setTitle(_ url: URL, _ title: String?) {
        for i in songs.indices where songs[i].url == url { songs[i].ownTitle = title }
    }

    // MARK: Transport

    /// Picks the song under the playhead, so the list and the detail show it.
    func follow(_ id: UUID) {
        guard selection != [id] else { return }
        selection = [id]
        follows += 1
    }

    func seek(_ id: UUID, to seconds: Double) {
        follow(id)
        jump = player.seek(id, to: seconds)
        play.songID = id
        play.seconds = seconds
        position = seconds
        self.seconds = seconds
        if currentID != id { currentID = id }
    }

    var currentIndex: Int? { songs.firstIndex { $0.id == currentID } }

    func step(_ by: Int) {
        guard let i = currentIndex else { return }
        if by < 0, play.seconds > 3 || i == 0 { seek(songs[i].id, to: 0); return }
        guard songs.indices.contains(i + by) else { return }
        seek(songs[i + by].id, to: 0)
    }

    /// Plays from 10 seconds before the end of a song, straight into the next one.
    func hearChange(from song: Song) {
        guard let duration = song.analysis?.duration else { return }
        player.play(song.id, at: max(0, duration - 10))
    }

    var canHearChange: Bool {
        guard let i = currentIndex ?? songs.indices.first else { return false }
        return i < songs.count - 1 && songs[i].analysis != nil
    }
    func hearCurrentChange() {
        if canHearChange, let i = currentIndex ?? songs.indices.first { hearChange(from: songs[i]) }
    }
}

/// An album cover as it is in the file, and a small copy to draw. A big picture takes 15 MB or more once unpacked.
struct Cover: @unchecked Sendable {
    let data: Data
    let small: NSImage
    init?(_ data: Data) {
        self.data = data
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 368] as CFDictionary
        if let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
            small = NSImage(cgImage: image, size: .zero)
        } else if let image = NSImage(data: data) { small = image } else { return nil }
    }
}
