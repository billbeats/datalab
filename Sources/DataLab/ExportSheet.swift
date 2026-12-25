import AppKit
import OrderCore
import SwiftUI

struct ExportSheet: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var kind = ExportKind.wav24
    /// Joins the songs in place of separate files: one file for each side when the sides are split, otherwise one for all of them.
    @State private var joined = false
    @State private var job: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var current = ""
    @State private var folder: URL?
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
                    .foregroundStyle(Color.dim)
                if !art.isEmpty { Text(art).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true) }
            } else {
                choices
            }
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
                    Button("Show in Finder") {
                        if let folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                    }.buttonStyle(LabButton())
                    Button("Done") { dismiss() }.buttonStyle(LabButton(primary: true)).keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { dismiss() }.buttonStyle(LabButton()).keyboardShortcut(.cancelAction)
                    Button("Choose Location…", action: choosePlace).buttonStyle(LabButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .font(.system(size: 13)).padding(22).frame(width: 500)
        .background(Color.panel).foregroundStyle(Color.ink).tint(.accent)
        .interactiveDismissDisabled(job != nil)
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
            choice(.wav24, "24-bit WAV", "Best quality. Keeps each song's sample rate.")
            choice(.cd, "CD WAV", "16-bit, 44.1 kHz. Ready for CD burning software.")
            choice(.mp3, "High Quality MP3", "320 kbps.")
            if model.songs.count > 1 { joinBox }
            Text(joined ? "Makes a new “\(kind.rawValue)” folder where you choose, with the \(model.showsSides ? "two sides" : "one file"), a track list with every start time, and the artwork as its own file. Your originals are not changed."
                 : "Makes a new “\(kind.rawValue)” folder where you choose, with the songs numbered in this order and the artwork as its own file. Your originals are not changed.")
                .font(.system(size: 12)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
            if mp3s > 0 {
                Text(kind == .mp3 && joined
                     ? "\(mp3s) of these \(mp3s == 1 ? "is already an MP3" : "are already MP3s"). Joining them into one MP3 converts them again, which lowers the quality a little."
                     : kind == .mp3
                     ? "\(mp3s) of these \(mp3s == 1 ? "is already an MP3 and is" : "are already MP3s and are") copied as is, since converting again would lower the quality."
                     : "\(mp3s) of these \(mp3s == 1 ? "is an MP3" : "are MP3s"). Turning an MP3 into a WAV does not bring back lost quality.")
                    .font(.system(size: 12)).foregroundStyle(Color.hot).fixedSize(horizontal: false, vertical: true)
            }
        }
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

    private func choice(_ value: ExportKind, _ title: String, _ detail: String) -> some View {
        Button { kind = value } label: {
            HStack(spacing: 12) {
                Image(systemName: kind == value ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(kind == value ? Color.accent : .faint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Color.dim)
                }
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.row, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(kind == value ? Color.accent : .line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(kind == value ? .isSelected : [])
    }

    private func choosePlace() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "A “\(kind.rawValue)” folder will be made in the place you pick."
        if panel.runModal() == .OK, let place = panel.url { start(in: place) }
    }

    private func start(in place: URL) {
        let kind = kind
        let songs = model.songs.indices.map { (id: model.songs[$0].id, source: model.songs[$0].url, name: model.numbered($0), title: model.title(model.songs[$0])) }
        problems = []
        failedCount = 0
        do { folder = try makeExportFolder(kind, in: place) }
        catch { problems = ["Could not make the folder: " + error.localizedDescription]; return }
        guard let folder else { return }
        if joined, songs.count > 1 { return startJoined(kind, in: folder) }
        job = Task {
            if model.listening { current = "Finding tempo and key…" }
            await model.finishListening()
            for (i, song) in songs.enumerated() {
                current = "\(i + 1) of \(songs.count): \(song.name)"
                let target = folder.appendingPathComponent(song.name + "." + kind.fileExtension)
                let fill = model.fill(song.id), track = model.track(song.id)
                let work = Task.detached(priority: .userInitiated) {
                    try exportSong(song.source, as: kind, to: target, title: song.title, track: track, fill: fill) { part in
                        Task { @MainActor in progress = max(progress, (Double(i) + part) / Double(songs.count)) }
                    }
                }
                do {
                    let carried = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                    if !carried { problems.append("\(song.name): exported, but its info could not be carried over.") }
                } catch is CancellationError {
                    problems.append("Stopped. Songs already exported are still in the folder.")
                    failedCount += songs.count - i
                    break
                } catch {
                    problems.append("\(song.name): \(error.localizedDescription)")
                    failedCount += 1
                }
            }
            await saveCovers(songs.map { (source: $0.source, name: $0.name) }, to: folder)
            job = nil
            finished = true
        }
    }

    private func saveCovers(_ sources: [(source: URL, name: String)], to folder: URL) async {
        do {
            let covers = try await Task.detached { try exportCovers(sources, to: folder) }.value
            art = covers.isEmpty ? "No artwork was saved, because these songs don't have any yet. Add it in Album Info."
                : covers.map { "Artwork: " + $0.lastPathComponent + pixels($0) }.joined(separator: "\n")
        } catch { problems.append("The artwork could not be saved: \(error.localizedDescription)") }
    }

    private func startJoined(_ kind: ExportKind, in folder: URL) {
        let songs = model.songs.map { SideSong(url: $0.url, title: model.title($0)) }
        let covers = model.songs.indices.map { (source: model.songs[$0].url, name: model.numbered($0)) }
        let album = model.name(.album).trimmingCharacters(in: .whitespacesAndNewlines), artist = model.name(.artist).trimmingCharacters(in: .whitespacesAndNewlines)
        // One part with no name is the whole list.
        let parts = model.showsSides ? [("Side A", Array(songs[..<model.split])), ("Side B", Array(songs[model.split...]))] : [("", songs)]
        // A file name can't hold these, or start with a dot.
        let safe = String(album.map { "/:\0\n".contains($0) ? "-" : $0 }.drop { $0 == "." }.prefix(120))
        job = Task {
            var made: [(name: String, file: String, songs: [SideSong], result: SideResult)] = []
            let shared = await Task.detached { AlbumInfo(songs.map { (try? SongInfo.read($0.url)) ?? ID3Tag() }).shared }.value
            for (i, part) in parts.enumerated() {
                let (name, list) = part
                let shownName = name.isEmpty ? "All songs" : name
                current = shownName
                let file = ([safe, name].filter { !$0.isEmpty }.joined(separator: " - ")).ifEmpty("All Songs") + "." + kind.fileExtension, target = folder.appendingPathComponent(file)
                var tag = shared
                tag[.title] = [album, name].filter { !$0.isEmpty }.joined(separator: " - "); tag[.album] = album; tag[.artist] = artist; tag[.track] = name.isEmpty ? "" : "\(i + 1)"
                let work = Task.detached(priority: .userInitiated) { [tag] in
                    try exportSide(list, as: kind, to: target, tag: tag) { part in
                        Task { @MainActor in progress = max(progress, (Double(i) + part) / Double(parts.count)) }
                    }
                }
                do {
                    let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                    made.append((name, file, list, result))
                    if !result.tagged { problems.append("\(shownName): exported, but the album info could not be written into it.") }
                } catch is CancellationError {
                    problems.append(made.isEmpty ? "Stopped before a file was finished." : "Stopped. Side A is still in the folder.")
                    break
                } catch { problems.append("\(shownName): not made. \(error.localizedDescription)") }
            }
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
