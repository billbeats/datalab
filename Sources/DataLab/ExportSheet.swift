import AppKit
import DataLabCore
import SwiftUI

struct ExportSheet: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var kind = ExportKind.wav24
    private enum Making { case sound, video, teaser }
    @State private var making = Making.sound
    /// Makes a video of all the songs in place of sound files.
    private var video: Bool { making == .video }
    private var teaser: Bool { making == .teaser }
    @State private var part = PartPlayer()
    @State private var shape = VideoShape.wide
    @State private var upload = false
    /// Whether an uploaded video is also saved on the Mac.
    @State private var keep = false
    private var direct: Bool { video && upload && !keep }
    /// What was made is still in the temporary folder, and goes when the window closes unless it is saved.
    @State private var temporary = false
    /// Kept when an upload didn't finish, so it can be tried again.
    @State private var waiting: YouTubeJob?
    @State private var uploaded: YouTubeVideo?
    private let youTube = YouTubeAccount.shared
    /// Joins the songs in place of separate files: one file for each side when the sides are split, otherwise one for all of them.
    @State private var joined = false
    @State private var job: Task<Void, Never>?
    @State private var progress = 0.0
    /// How far along each file is, when several are made at once.
    @State private var parts: [Double] = []
    @State private var current = ""
    @State private var folder: URL?
    /// Teasers go straight into the picked place, so these are what Finder shows.
    @State private var teasers: [URL] = []
    @State private var finished = false
    @State private var problems: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(finished ? "Export Finished" : "Export").font(.head(24, .heavy))
            if job != nil {
                ProgressView(value: progress)
                Text(current).foregroundStyle(Color.dim).lineLimit(1)
            } else if finished {
                Text(joinedMade ?? "\(model.songs.count - failedCount) of \(model.songs.count) songs are in the \(folder?.lastPathComponent ?? "") folder.")
                    .foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
                if !art.isEmpty { Text(art).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true) }
            } else if teaser {
                HStack(alignment: .top, spacing: 22) { choices.frame(width: 456); TeaserScreen(model: model, draft: model.teaser, player: part) }
            } else {
                choices
            }
            if finished, waiting != nil, !youTube.problem.isEmpty { Text(youTube.problem).foregroundStyle(Color.hot).fixedSize(horizontal: false, vertical: true) }
            if !problems.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) { ForEach(problems, id: \.self) { Text($0) } }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 12)).foregroundStyle(Color.hot).frame(maxHeight: 90)
            }
            HStack {
                Spacer()
                if job != nil {
                    Button("Stop") { job?.cancel() }.buttonStyle(LabButton()).keyboardShortcut(.cancelAction)
                } else if finished {
                    if temporary { Button(waiting == nil ? "Save Thumbnail…" : "Save Video…", action: saveTemporary).buttonStyle(LabButton()) }
                    else if folder != nil {
                        Button("Show in Finder") {
                            if let folder { NSWorkspace.shared.activateFileViewerSelecting(teasers.isEmpty ? [folder] : teasers) }
                        }.buttonStyle(LabButton())
                    }
                    if let waiting { Button(youTube.ready ? "Upload Again" : "Sign In to YouTube") { if youTube.ready { again(waiting) } else { youTube.signIn() } }.buttonStyle(LabButton()).disabled(youTube.signingIn) }
                    if let uploaded { Button("Open in YouTube Studio") { NSWorkspace.shared.open(uploaded.studio) }.buttonStyle(LabButton()) }
                    // Return doesn't throw away what isn't saved.
                    if temporary { Button("Discard") { drop(); dismiss() }.buttonStyle(LabButton()) }
                    else { Button("Done") { dismiss() }.buttonStyle(LabButton(primary: true)).keyboardShortcut(.defaultAction) }
                } else {
                    Button("Cancel") { dismiss() }.buttonStyle(LabButton()).keyboardShortcut(.cancelAction)
                    Button(direct ? "Upload" : "Choose Location…") { if direct { startDirect() } else { choosePlace() } }.buttonStyle(LabButton(primary: true))
                        .keyboardShortcut(.defaultAction).disabled(video && upload && !youTube.ready)
                }
            }
        }
        .font(.system(size: 13)).padding(22).frame(width: teaser && job == nil && !finished ? 702 : 500)
        .background(Color.panel).foregroundStyle(Color.ink).tint(.accent)
        .interactiveDismissDisabled(job != nil || temporary)
        .onDisappear { part.stop() }
        .task(id: teaser) { if teaser { await model.teaser.read(model.songs) } }
    }

    @State private var failedCount = 0
    @State private var art = ""
    /// What to say at the end of a joined export.
    @State private var joinedMade: String?

    private func pixels(_ url: URL) -> String {
        guard let image = NSImageRep(contentsOf: url) else { return "" }
        return " (\(image.pixelsWide) × \(image.pixelsHigh))"
    }

    private var choices: some View {
        let mp3s = model.songs.filter { $0.url.pathExtension.lowercased() == "mp3" }.count
        return VStack(alignment: .leading, spacing: 8) {
            choice("24-bit WAV", "Best quality. Keeps each song's sample rate.", picked: making == .sound && kind == .wav24) { kind = .wav24; making = .sound }
            choice("CD WAV", "16-bit, 44.1 kHz. Ready for CD burning software.", picked: making == .sound && kind == .cd) { kind = .cd; making = .sound }
            choice("High Quality MP3", "320 kbps.", picked: making == .sound && kind == .mp3) { kind = .mp3; making = .sound }
            choice("YouTube Video", "One MP4 with the cover, a moving wave and song titles.", picked: video) { making = .video }
            choice("Social Teaser", "A short video of a song's most hype part, tall or square.", picked: teaser) { pickTeaser() }
            if teaser { TeaserBox(model: model, draft: model.teaser, player: part) } else if video { shapes; YouTubeBox(on: $upload); if upload, youTube.ready { keepBox } } else if model.songs.count > 1 { joinBox }
            if !(video && upload && !youTube.ready) { Text(direct ? "Makes the video, sends it to YouTube, then removes it from this Mac. Your originals are not changed."
                 : teaser ? "Saves an MP4 for each teaser straight to the place you choose, with its shape in the name, \(model.teaser.shapes.map { "\($0.size.width) × \($0.size.height)" }.joined(separator: " and ")). Your originals are not changed."
                 : video ? "Makes a new “\(videoFolder)” folder where you choose, with the video, a thumbnail picture, a track list and the artwork. The video has a chapter for each song. \(upload ? "" : "For chapters on YouTube, paste the track list's times into the description. ")Your originals are not changed."
                 : joined ? "Makes a new “\(kind.rawValue)” folder where you choose, with the \(model.showsSides ? "two sides" : "one file"), a track list with every start time, and the artwork as its own file. Your originals are not changed."
                 : "Makes a new “\(kind.rawValue)” folder where you choose, with the songs numbered in this order and the artwork as its own file. Your originals are not changed.")
                .font(.system(size: 12)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true) }
            if mp3s > 0, making == .sound {
                Text(kind == .mp3 && joined
                     ? "\(mp3s) of these \(mp3s == 1 ? "is already an MP3" : "are already MP3s"). Joining them into one MP3 converts them again, which lowers the quality a little."
                     : kind == .mp3
                     ? "\(mp3s) of these \(mp3s == 1 ? "is already an MP3 and is" : "are already MP3s and are") copied as is, since converting again would lower the quality."
                     : "\(mp3s) of these \(mp3s == 1 ? "is an MP3" : "are MP3s"). Turning an MP3 into a WAV does not bring back lost quality.")
                    .font(.system(size: 12)).foregroundStyle(Color.hot).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var keepBox: some View {
        Toggle(isOn: $keep) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Keep a copy on this Mac").fontWeight(.semibold)
                Text(keep ? "Saves the video, thumbnail and track list in a folder you choose." : "Nothing is left behind. The video still needs room on this Mac until it is uploaded.")
                    .font(.system(size: 12)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 6)
        }
        .toggleStyle(.checkbox).padding(.horizontal, 14).padding(.vertical, 6)
    }

    private let videoFolder = "YouTube Video"
    private var folderName: String { video ? videoFolder : kind.rawValue }

    private func pickTeaser() {
        guard !teaser else { return }
        let draft = model.teaser
        draft.forget(except: model.songs)
        // A picked song is most likely the one it is for.
        if !draft.used || draft.picked != nil, model.selection.count == 1 { draft.picked = model.selection.first }
        draft.used = true
        making = .teaser
    }

    private var shapes: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Shape").fontWeight(.semibold)
                ForEach(VideoShape.allCases) { value in
                    Button { shape = value } label: {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).strokeBorder(lineWidth: 1.5)
                                .frame(width: value == .wide ? 20 : 11, height: value == .tall ? 20 : 11).frame(height: 20)
                            Text(value.rawValue)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .foregroundStyle(shape == value ? Color.accent : .dim)
                        .background(Color.row, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(shape == value ? Color.accent : .line))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(shape == value ? .isSelected : [])
                }
            }
            Text(shapeNote).font(.system(size: 12)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
    }
    private var shapeNote: String {
        let what = switch shape {
        case .wide: "1920 × 1080, for a regular YouTube video."
        case .square: "1080 × 1080, for social posts."
        case .tall: "1080 × 1920, for phones."
        }
        guard !model.measuring else { return what }
        // 8 Mbps of picture and 320 kbps of sound.
        let gigabytes = model.durations.reduce(0, +) * 8.32 / 8000
        return what + " Up to about " + (gigabytes < 0.95 ? "\(max(1, Int((gigabytes * 10).rounded(.up))) * 100) MB." : String(format: "%.1f GB.", gigabytes))
    }

    private var joinBox: some View {
        let split = model.split, count = model.songs.count
        func side(_ name: String, _ songs: Range<Int>) -> String {
            let which = songs.count == 1 ? "song \(songs.lowerBound + 1)" : "songs \(songs.lowerBound + 1) to \(songs.upperBound)"
            return "Side \(name): \(which), \(clock(model.durations[songs].reduce(0, +)))."
        }
        return Toggle(isOn: $joined) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.showsSides ? "Export Side A and Side B as two files" : "Export all songs as one file").fontWeight(.semibold)
                Text(model.measuring ? "Ready once every song has been read."
                     : model.showsSides ? side("A", 0..<split) + " " + side("B", split..<count)
                     : "\(count) songs in this order, \(clock(model.durations.reduce(0, +))). Good for YouTube.")
                    .font(.system(size: 12)).foregroundStyle(Color.dim)
                if joined {
                    Text("Uses the file type picked above. Whole songs back to back, at their own level. " + (model.showsSides ? "For a vinyl or cassette master, pick 24-bit WAV."
                         : "The track list's times can be pasted into a YouTube description as chapters. 24-bit WAV gives the best quality."))
                        .font(.system(size: 12)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 6)
        }
        .toggleStyle(.checkbox).disabled(model.measuring).padding(.horizontal, 14).padding(.vertical, 6)
    }

    private func choice(_ title: String, _ detail: String, picked: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(spacing: 12) {
                Image(systemName: picked ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(picked ? Color.accent : .faint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Color.dim)
                }
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, teaser ? 7 : 10)   // leaves room for the teaser's own choices
            .background(Color.row, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(picked ? Color.accent : .line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func startDirect() {
        problems = []; failedCount = 0
        do { let made = try UploadScratch.make(); (folder, temporary) = (made, true); startVideo(in: made) }
        catch { problems = ["Could not make the video: " + error.localizedDescription] }
    }
    /// Moves what is in the temporary folder to a place of the person's choosing.
    private func saveTemporary() {
        guard let from = folder, let place = askPlace("Save Here", videoFolder) else { return }
        do {
            let to = try makeExportFolder(videoFolder, in: place)
            for file in try FileManager.default.contentsOfDirectory(at: from, includingPropertiesForKeys: nil) {
                try FileManager.default.moveItem(at: file, to: to.appendingPathComponent(file.lastPathComponent))
            }
            if let old = waiting {
                waiting = YouTubeJob(file: to.appendingPathComponent(old.file.lastPathComponent), thumbnail: to.appendingPathComponent(old.thumbnail.lastPathComponent), title: old.title, description: old.description)
            }
            UploadScratch.remove(from)
            (folder, temporary) = (to, false)
            joinedMade = "Saved in the \(to.lastPathComponent) folder."
        } catch { problems.append("Could not save it: " + error.localizedDescription) }
    }

    private func choosePlace() {
        if let place = askPlace("Export Here", teaser ? nil : folderName) { start(in: place) }
    }
    private func askPlace(_ prompt: String, _ name: String?) -> URL? {
        if let place = YouTubeAccount.testPlace { return place }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = name.map { "A “\($0)” folder will be made in the place you pick." } ?? "The teasers are saved right in the place you pick."
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func start(in place: URL) {
        let kind = kind
        let songs = model.songs.indices.map { (id: model.songs[$0].id, source: model.songs[$0].url, name: model.numbered($0), title: model.title(model.songs[$0])) }
        problems = []
        failedCount = 0
        if teaser { folder = place; return startTeasers(in: place) }
        do { folder = try makeExportFolder(folderName, in: place) }
        catch { problems = ["Could not make the folder: " + error.localizedDescription]; return }
        guard let folder else { return }
        if video { return startVideo(in: folder) }
        if joined, songs.count > 1 { return startJoined(kind, in: folder) }
        job = Task {
            if model.listening { current = "Finding tempo and key…" }
            await model.finishListening()
            parts = songs.map { _ in 0 }
            current = "0 of \(songs.count) songs done"
            let work = songs.enumerated().map { i, song in
                let target = folder.appendingPathComponent(song.name + "." + kind.fileExtension)
                let fill = model.fill(song.id), track = model.track(song.id)
                return { @Sendable in
                    try exportSong(song.source, as: kind, to: target, title: song.title, track: track, fill: fill) { part in Task { @MainActor in move(i, part) } }
                }
            }
            let results = await sideBySide(work) { done in Task { @MainActor in current = "\(done) of \(songs.count) songs done" } }
            for (song, result) in zip(songs, results) {
                switch result {
                case .success(true): break
                case .success(false): problems.append("\(song.name): exported, but its info could not be carried over.")
                case .failure(let error) where !(error is CancellationError): problems.append("\(song.name): \(error.localizedDescription)"); failedCount += 1
                default: failedCount += 1   // stopped
                }
            }
            if results.contains(where: stopped) { problems.append("Stopped. Songs already exported are still in the folder.") }
            await saveCovers(songs.map { (source: $0.source, name: $0.name) }, to: folder)
            job = nil
            finished = true
        }
    }

    private func move(_ i: Int, _ part: Double) {
        guard job != nil, parts.indices.contains(i) else { return }
        parts[i] = max(parts[i], part)
        progress = parts.reduce(0, +) / Double(parts.count)
    }
    private func stopped<T>(_ result: Result<T, Error>?) -> Bool {
        switch result {
        case .none: true
        case .failure(let error): error is CancellationError
        case .success: false
        }
    }

    private func saveCovers(_ sources: [(source: URL, name: String)], to folder: URL) async {
        do {
            let covers = try await Task.detached { try exportCovers(sources, to: folder) }.value
            art = covers.isEmpty ? "No artwork was saved, because these songs don't have any yet. Add it in Album Info."
                : covers.map { "Artwork: " + $0.lastPathComponent + pixels($0) }.joined(separator: "\n")
        } catch { problems.append("The artwork could not be saved: \(error.localizedDescription)") }
    }

    /// The album and artist from the top bar, and the album as a file name, which can't hold some characters or start with a dot.
    private var names: (album: String, artist: String, safe: String) {
        let album = model.name(.album).trimmingCharacters(in: .whitespacesAndNewlines)
        return (album, model.name(.artist).trimmingCharacters(in: .whitespacesAndNewlines), String(album.map { "/:\0\n".contains($0) ? "-" : $0 }.drop { $0 == "." }.prefix(120)))
    }

    private func startVideo(in folder: URL) {
        let songs = model.songs.map { SideSong(url: $0.url, title: model.title($0)) }, shape = shape
        let covers = model.songs.indices.map { (source: model.songs[$0].url, name: model.numbered($0)) }
        let (album, artist, safe) = names, upload = upload
        let file = safe.ifEmpty("All Songs") + ".mp4"
        job = Task {
            current = "Listening to the songs…"
            let work = Task.detached(priority: .userInitiated) {
                let cover = songs.lazy.compactMap { try? SongInfo.read($0.url).cover }.first
                return try exportVideo(songs, shape: shape, album: album, artist: artist, cover: cover, to: folder.appendingPathComponent(file),
                                       thumbnail: folder.appendingPathComponent("Thumbnail.jpg")) { part in
                    Task { @MainActor in
                        progress = max(progress, part)
                        if part > 0.06 { current = "Making the video. You can keep using your Mac." }
                    }
                }
            }
            do {
                let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                joinedMade = temporary ? "The video is made, but it is not on YouTube yet." : "\(file) is in the \(folder.lastPathComponent) folder, with a thumbnail and the track list."
                do {
                    try Data(chapterList(album: album, artist: artist, file: file, songs: songs, result: result).utf8)
                        .write(to: folder.appendingPathComponent("Track List.txt"), options: .withoutOverwriting)
                } catch { problems.append("The track list could not be saved: \(error.localizedDescription)") }
                await saveCovers(covers, to: folder)
                if temporary { art = "" }
                if upload, !Task.isCancelled {
                    let words = youTubeWords(album: album, artist: artist, songs: songs, result: result)
                    await send(YouTubeJob(file: folder.appendingPathComponent(file), thumbnail: folder.appendingPathComponent("Thumbnail.jpg"), title: words.title, description: words.description))
                }
            } catch {
                joinedMade = "No video was made."
                if temporary { drop() }
                problems.append(error is CancellationError ? "Stopped before the video was finished." : error.localizedDescription)
            }
            job = nil
            finished = true
        }
    }

    private func startTeasers(in folder: URL) {
        part.stop()
        let draft = model.teaser, songs = draft.songs(model), look = draft.look
        let work = songs.flatMap { song in
            let name = model.numbered(model.songs.firstIndex { $0.id == song.id } ?? 0), words = model.teaserWords(song)
            return draft.shapes.map { (song: song, shape: $0, name: "\(name) - Teaser \($0.rawValue)", words: words) }
        }
        progress = 0; teasers = []
        job = Task {
            current = "Finding the best part of each song…"
            await draft.read(songs)
            var stopped = false
            for (i, item) in work.enumerated() where !stopped {
                guard let part = draft.part(item.song.id) else {
                    problems.append("\(item.name): not made. \(draft.failed[item.song.id] ?? "It could not be read.")"); continue
                }
                current = work.count > 1 ? "Teaser \(i + 1) of \(work.count): \(item.words.title), \(item.shape.rawValue.lowercased())" : "Making the teaser…"
                let file = freeName(item.name, "mp4", in: folder), url = item.song.url, shape = item.shape, words = item.words, count = Double(work.count)
                let making = Task.detached(priority: .userInitiated) {
                    try exportTeaser(url, part: part, look: look, shape: shape, words: words, cover: try? SongInfo.read(url).cover, to: file) { done in
                        Task { @MainActor in progress = max(progress, (Double(i) + done) / count) }
                    }
                }
                do {
                    try await withTaskCancellationHandler { try await making.value } onCancel: { making.cancel() }
                    teasers.append(file)
                } catch {
                    if error is CancellationError { stopped = true } else { problems.append("\(item.name): not made. \(error.localizedDescription)") }
                }
            }
            if stopped { problems.append(teasers.isEmpty ? "Stopped before a teaser was finished." : "Stopped. Teasers already made are still there.") }
            joinedMade = teasers.isEmpty ? "No teaser was made." : teasers.count == 1 && work.count == 1 ? "\(teasers[0].lastPathComponent) is in \(folder.lastPathComponent)."
                : "\(teasers.count) of \(work.count) teasers are in \(folder.lastPathComponent)."
            job = nil
            finished = true
        }
    }

    private func drop() {
        if let folder { UploadScratch.remove(folder) }
        (folder, temporary) = (nil, false)
    }

    private func again(_ work: YouTubeJob) {
        problems = []; finished = false
        job = Task { await send(work); job = nil; finished = true }
    }
    private func send(_ work: YouTubeJob) async {
        progress = 0; waiting = work
        current = "Uploading to YouTube…"
        do {
            let (video, thumbnail) = try await youTube.upload(work) { part in
                Task { @MainActor in
                    progress = max(progress, part)
                    current = progress < 1 ? "Uploading to YouTube, \(Int(progress * 100))%. You can keep using your Mac." : "Adding the thumbnail…"
                }
            }
            (uploaded, waiting) = (video, nil)
            joinedMade = "\(work.file.lastPathComponent) is on \(video.channel.isEmpty ? "your channel" : video.channel) as Private, so only you can see it. YouTube may need a while to finish processing it. " + (temporary ? "No copy was kept on this Mac." : "The video, thumbnail and track list are also in the \(work.file.deletingLastPathComponent().lastPathComponent) folder.")
            if let thumbnail { problems.append(thumbnail) }
            if temporary {
                // The picture is kept for adding by hand when YouTube didn't take it.
                if thumbnail == nil { drop() } else {
                    UploadScratch.remove(work.file)
                    joinedMade! += " The thumbnail is removed when you press Discard, unless you save it."
                }
            }
        } catch {
            problems.append(Task.isCancelled ? temporary ? "The upload was stopped." : "The upload was stopped. The video is finished and in the folder." : "Not uploaded. " + YouTubeAccount.words(error))
            if temporary { joinedMade = "The video is made, but it is not on YouTube yet. It is removed when you press Discard, unless you save it." }
        }
    }

    private func startJoined(_ kind: ExportKind, in folder: URL) {
        let songs = model.songs.map { SideSong(url: $0.url, title: model.title($0)) }
        let covers = model.songs.indices.map { (source: model.songs[$0].url, name: model.numbered($0)) }
        let (album, artist, safe) = names
        // One part with no name is the whole list.
        let sides = model.showsSides ? [("Side A", Array(songs[..<model.split])), ("Side B", Array(songs[model.split...]))] : [("", songs)]
        job = Task {
            var made: [(name: String, file: String, songs: [SideSong], result: SideResult)] = []
            let shared = await Task.detached { AlbumInfo(songs.map { (try? SongInfo.read($0.url)) ?? ID3Tag() }).shared }.value
            self.parts = sides.map { _ in 0 }
            current = sides.count > 1 ? "Side A and Side B" : "All songs"
            var files: [String] = [], work: [@Sendable () throws -> SideResult] = []
            for (i, side) in sides.enumerated() {
                let (name, list) = side
                let file = ([safe, name].filter { !$0.isEmpty }.joined(separator: " - ")).ifEmpty("All Songs") + "." + kind.fileExtension, target = folder.appendingPathComponent(file)
                var tag = shared
                tag[.title] = [album, name].filter { !$0.isEmpty }.joined(separator: " - "); tag[.album] = album; tag[.artist] = artist; tag[.track] = name.isEmpty ? "" : "\(i + 1)"
                files.append(file)
                work.append { [tag] in try exportSide(list, as: kind, to: target, tag: tag) { part in Task { @MainActor in move(i, part) } } }
            }
            let results = await sideBySide(work)
            for (i, side) in sides.enumerated() {
                let shownName = side.0.isEmpty ? "All songs" : side.0
                switch results[i] {
                case .success(let result):
                    made.append((side.0, files[i], side.1, result))
                    if !result.tagged { problems.append("\(shownName): exported, but the album info could not be written into it.") }
                case .failure(let error) where !(error is CancellationError): problems.append("\(shownName): not made. \(error.localizedDescription)")
                default: break
                }
            }
            if results.contains(where: stopped) { problems.append(made.first.map { "Stopped. \($0.name) is still in the folder." } ?? "Stopped before a file was finished.") }
            if !made.isEmpty {
                do {
                    let list = model.showsSides ? trackList(album: album, artist: artist, sides: made.map { (String($0.name.suffix(1)), $0.file, $0.songs, $0.result) })
                        : chapterList(album: album, artist: artist, file: made[0].file, songs: made[0].songs, result: made[0].result)
                    try Data(list.utf8).write(to: folder.appendingPathComponent("Track List.txt"), options: .withoutOverwriting)
                } catch { problems.append("The track list could not be saved: \(error.localizedDescription)") }
                await saveCovers(covers, to: folder)
            }
            joinedMade = made.isEmpty ? "No file was made." : (made.count == 2 ? "Side A and Side B are" : made[0].name.isEmpty ? "\(made[0].file) is" : "\(made[0].name) is")
                + " in the \(folder.lastPathComponent) folder, with the track list."
            job = nil
            finished = true
        }
    }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}
