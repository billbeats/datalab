import AppKit
import DataLabCore
import SwiftUI
import UniformTypeIdentifiers

extension TagField {
    var label: String {
        switch self {
        case .title: return "Title"
        case .artist: return "Artist"
        case .album: return "Album"
        case .albumArtist: return "Album artist"
        case .track: return "Track"
        case .disc: return "Disc"
        case .year: return "Year"
        case .genre: return "Genre"
        case .composer: return "Composer"
        case .publisher: return "Label"
        case .bpm: return "BPM"
        case .isrc: return "ISRC"
        case .copyright: return "Copyright"
        case .comment: return "Comment"
        case .lyrics: return "Lyrics"
        case .key: return "Key"
        }
    }
}

/// Renames a song's file and, for an MP3 or WAV, edits the info stored inside it.
struct InfoSheet: View {
    let model: Model
    let song: Song
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    /// The title that goes with the name in the box. The Title box follows it until it is changed by hand.
    @State private var fileTitle = ""
    @State private var original: ID3Tag?
    @State private var tag = ID3Tag()
    @State private var problem: String?
    @State private var saving = false
    @FocusState private var nameFocused: Bool

    private var hasInfo: Bool { SongInfo.canEdit(song.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("File name").font(.system(size: 12)).foregroundStyle(Color.dim)
                HStack(spacing: 6) {
                    TextField("File name", text: $name).labelsHidden().focused($nameFocused)
                    Text("." + song.url.pathExtension).foregroundStyle(Color.dim)
                }
            }
            if original != nil {
                Divider()
                HStack(alignment: .top, spacing: 20) {
                    fields
                    CoverWell(cover: $tag.cover, prompt: "Drop a cover picture here") { problem = $0 }
                }
            } else if !hasInfo {
                Text("Song info like artist and album can be added to MP3 and WAV files only.")
                    .font(.system(size: 12)).foregroundStyle(Color.dim)
            }
            if let problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(Color.hot).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(SongInfo.isWAV(song.url) ? "Saves straight to the file. Some players ignore info in WAVs." : "Saves straight to the file.").font(.system(size: 12)).foregroundStyle(Color.dim)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(LabButton()).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(LabButton(primary: true)).keyboardShortcut(.defaultAction).disabled(saving)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20).background(Color.panel).frame(width: original == nil ? 460 : 660)
        .foregroundStyle(Color.ink).tint(.accent)
        .onAppear(perform: load)
        .onChange(of: name) {
            let new = model.fileTitle(name.trimmingCharacters(in: .whitespaces))
            if tag[.title] == fileTitle { tag[.title] = new }
            fileTitle = new
        }
        .onChange(of: model.fill(song.id)) { if original != nil, !saving { tag.fillEmpty($1) } }
    }

    private var fields: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
            wide(.title); wide(.artist); wide(.album); wide(.albumArtist)
            pair(.track, .disc); pair(.year, .genre); pair(.bpm, .key)
            wide(.isrc); wide(.composer); wide(.publisher); wide(.copyright); wide(.comment)
            GridRow(alignment: .top) {
                label(.lyrics)
                TextEditor(text: binding(.lyrics)).font(.system(size: 13)).frame(height: 64)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.line))
                    .accessibilityLabel("Lyrics").gridCellColumns(3)
            }
        }
    }

    private func label(_ field: TagField) -> some View {
        Text(field.label).font(.system(size: 12)).foregroundStyle(Color.dim).gridColumnAlignment(.trailing)
    }
    private func input(_ field: TagField) -> some View {
        TextField(field.label, text: binding(field), prompt: Text(field == .track ? "3 or 3/12" : field == .key ? "Am or F" : "")).labelsHidden()
    }
    private func wide(_ field: TagField) -> some View {
        GridRow { label(field); input(field).gridCellColumns(3) }
    }
    private func pair(_ a: TagField, _ b: TagField) -> some View {
        GridRow { label(a); input(a); label(b); input(b) }
    }
    private func binding(_ field: TagField) -> Binding<String> {
        Binding(get: { tag[field] }, set: { tag[field] = $0 })
    }

    private func load() {
        name = song.name
        fileTitle = model.fileTitle(song.name)
        nameFocused = true
        guard hasInfo else { return }
        do {
            tag = try SongInfo.read(song.url)
            original = tag
            tag[.title] = model.title(song)
            tag.fillEmpty(model.fill(song.id))
            if let track = model.track(song.id) { tag[.track] = track }
        } catch { problem = error.localizedDescription + " You can still rename it." }
    }

    private func save() {
        guard let original else { return finish { nil } }
        if tag[.year] != original[.year], !isYear(tag[.year]) {
            problem = "Year needs four digits, like 2026."
            return
        }
        let edited = tag, url = song.url
        finish {
            let fields = TagField.allCases.filter { edited[$0] != original[$0] }
            guard !fields.isEmpty || edited.cover != original.cover else { return nil }
            // Start from what is in the file now, in case another app changed it meanwhile.
            var latest = try SongInfo.read(url)
            for field in fields { latest[field] = edited[field] }
            if edited.cover != original.cover { latest.cover = edited.cover }
            try SongInfo.write(latest, to: url)
            return latest
        }
    }

    private func finish(_ work: @escaping @Sendable () throws -> ID3Tag?) {
        saving = true
        problem = nil
        Task {
            do {
                if let saved = try await Task.detached(operation: work).value {
                    original = saved
                    tag = saved
                }
                let title = tag[.title]
                if original != nil {
                    model.setTitle(song.url, title.isEmpty || title == fileTitle ? nil : title)
                    model.setTrack(song.id, tag[.track])
                    let heard = model.songs.first { $0.id == song.id }?.listened == true
                    model.setLeftEmpty(song.url, heard ? Set([.bpm, .key].filter { tag[$0].isEmpty }) : [])
                }
                try model.rename(song, to: name)
                model.readSaved()
                dismiss()
            } catch { problem = error.localizedDescription }
            saving = false
        }
    }
}

/// Shows a cover picture and lets one be dropped, chosen or removed.
struct CoverWell: View {
    @Binding var cover: Data?
    let prompt: String
    /// Called with a message when a picture can't be used, or nil when one was taken.
    let report: (String?) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let cover, let image = NSImage(data: cover) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Text(prompt).font(.system(size: 12)).foregroundStyle(Color.dim)
                        .multilineTextAlignment(.center).padding(12)
                }
            }
            .frame(width: 150, height: 150).background(Color.inset)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { set(url) } }
                }
                return true
            }
            Button("Choose Cover…") {
                if let url = chooseCover() { set(url) }
            }
            .buttonStyle(LabButton())
            if cover != nil { Button("Remove Cover") { cover = nil }.buttonStyle(LabButton()) }
        }
    }

    private func set(_ url: URL) {
        guard let data = coverData(url) else { return report("That picture could not be read.") }
        cover = data
        report(nil)
    }
}

/// A picture file as it goes into a song. JPEG and PNG stay as they are; anything else becomes a JPEG, which every player can show.
func coverData(_ url: URL) -> Data? {
    guard let data = try? Data(contentsOf: url), let image = NSBitmapImageRep(data: data) else { return nil }
    let ready = data.starts(with: [0xff, 0xd8]) || data.starts(with: [0x89, 0x50])
    return ready ? data : image.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
}

func chooseCover() -> URL? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    return panel.runModal() == .OK ? panel.url : nil
}
