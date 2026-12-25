import DataLabCore
import SwiftUI

/// Edits the info that every song shares, and writes it into all the files at once.
struct AlbumSheet: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var info: AlbumInfo?
    @State private var tag = ID3Tag()
    @State private var files: [URL] = []
    @State private var titles: [URL: String] = [:]
    @State private var tracks: [URL: String] = [:]
    /// Titles or track numbers in the files don't match the list.
    @State private var titlesChanged = false
    @State private var problems: [String] = []
    @State private var saved = 0
    @State private var saving = false
    @FocusState private var focused: TagField?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Album Info").font(.head(24, .heavy))
            Text("Fills in the same info on every song. Boxes you don't change are left as they are in each file. Titles are saved from the file names, track numbers from the song order, and an empty BPM or key from the sound. Composer, ISRC and lyrics stay with each song.")
                .foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
            if let info {
                HStack(alignment: .top, spacing: 20) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                        ForEach(AlbumInfo.fields, id: \.self) { field in
                            GridRow {
                                Text(field.label).font(.system(size: 12)).foregroundStyle(Color.dim).gridColumnAlignment(.trailing)
                                TextField(field.label, text: Binding(get: { tag[field] }, set: { tag[field] = $0 }),
                                          prompt: Text(info.mixed.contains(field) ? "Different on some songs" : ""))
                                    .labelsHidden().focused($focused, equals: field)
                            }
                        }
                    }
                    CoverWell(cover: $tag.cover, prompt: info.mixedCover ? "Covers differ. Drop one here to use it on every song" : "Drop a cover picture here") {
                        problems = $0.map { [$0] } ?? []
                    }
                }
                .disabled(saving)
            } else {
                ProgressView().controlSize(.small)
            }
            if !problems.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) { ForEach(problems, id: \.self) { Text($0) } }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 12)).foregroundStyle(Color.hot).frame(maxHeight: 80)
            }
            HStack {
                Text(saving ? "Saving \(saved + 1) of \(files.count)…" : "Saves straight to the files.")
                    .font(.system(size: 12)).foregroundStyle(Color.dim)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(LabButton()).keyboardShortcut(.cancelAction).disabled(saving)
                Button("Save to \(files.count) \(files.count == 1 ? "Song" : "Songs")", action: save)
                    .buttonStyle(LabButton(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(saving || files.isEmpty || !(titlesChanged || model.songs.contains { files.contains($0.url) && !$0.fill.isEmpty } || info?.hasChanges(in: tag) == true))
            }
        }
        .textFieldStyle(.roundedBorder).font(.system(size: 13))
        .padding(22).frame(width: 660).background(Color.panel).foregroundStyle(Color.ink).tint(.accent)
        .interactiveDismissDisabled(saving)
        .task { await load(keepProblems: false) }
    }

    /// Reads every file. Songs whose info can't be edited are named and left out.
    private func load(keepProblems: Bool) async {
        var seen: Set<URL> = []
        let urls = model.songs.map(\.url).filter { seen.insert($0).inserted }
        let (tags, good, bad) = await Task.detached {
            var tags: [ID3Tag] = [], good: [URL] = [], bad: [String] = []
            for url in urls {
                guard SongInfo.canEdit(url) else { bad.append("\(url.lastPathComponent): only MP3 and WAV info can be edited, so it is skipped."); continue }
                do { tags.append(try SongInfo.read(url)); good.append(url) }
                catch { bad.append("\(url.lastPathComponent) is skipped. \(error.localizedDescription)") }
            }
            return (tags, good, bad)
        }.value
        let fresh = AlbumInfo(tags)
        titles = Dictionary(model.songs.map { ($0.url, model.title($0)) }, uniquingKeysWith: { first, _ in first })
        tracks = Dictionary(model.songs.compactMap { song in model.track(song.id).map { (song.url, $0) } }, uniquingKeysWith: { first, _ in first })
        titlesChanged = zip(good, tags).contains { titles[$0] != $1[.title] || (tracks[$0] ?? $1[.track]) != $1[.track] }
        info = fresh
        tag = fresh.shared
        files = good
        if !keepProblems { problems = bad }
        focused = .artist
    }

    private func save() {
        guard let info else { return }
        guard info.shared[.year] == tag[.year] || isYear(tag[.year]) else {
            problems = ["Year needs four digits, like 2026."]
            return
        }
        let edited = tag, titles = titles, tracks = tracks
        let files = files
        problems = []
        saved = 0
        saving = true
        Task {
            await model.finishListening()
            let fills = Dictionary(model.songs.map { ($0.url, $0.fill) }, uniquingKeysWith: { first, _ in first })
            var failed: [String] = []
            for url in files {
                do { try await Task.detached { try info.write(edited, title: titles[url], track: tracks[url], fill: fills[url] ?? [:], to: url) }.value }
                catch { failed.append("\(url.lastPathComponent) was not changed. \(error.localizedDescription)") }
                saved += 1
            }
            saving = false
            model.readSaved()
            if failed.isEmpty { return dismiss() }
            problems = failed
            await load(keepProblems: true)
        }
    }
}

func isYear(_ text: String) -> Bool { text.isEmpty || text.wholeMatch(of: #/[0-9]{4}/#) != nil }
