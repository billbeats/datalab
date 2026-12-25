import AppKit
import OrderCore
import SwiftUI

struct ExportSheet: View {
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var kind = ExportKind.cd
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
                Text("\(model.songs.count - failedCount) of \(model.songs.count) songs are in the \(folder?.lastPathComponent ?? "") folder.")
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

    private func pixels(_ url: URL) -> String {
        guard let image = NSImageRep(contentsOf: url) else { return "" }
        return " (\(image.pixelsWide) × \(image.pixelsHigh))"
    }

    private var choices: some View {
        let mp3s = model.songs.filter { $0.url.pathExtension.lowercased() == "mp3" }.count
        return VStack(alignment: .leading, spacing: 8) {
            choice(.cd, "CD WAV", "16-bit, 44.1 kHz. Ready for CD burning software.")
            choice(.mp3, "High Quality MP3", "320 kbps.")
            choice(.wav24, "24-bit WAV", "Keeps each song's sample rate.")
            Text("Makes a new “\(kind.rawValue)” folder where you choose, with the songs numbered in this order and the artwork as its own file. Your originals are not changed.")
                .font(.system(size: 12)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
            if mp3s > 0 {
                Text(kind == .mp3
                     ? "\(mp3s) of these \(mp3s == 1 ? "is already an MP3 and is" : "are already MP3s and are") copied as is, since converting again would lower the quality."
                     : "\(mp3s) of these \(mp3s == 1 ? "is an MP3" : "are MP3s"). Turning an MP3 into a WAV does not bring back lost quality.")
                    .font(.system(size: 12)).foregroundStyle(Color.hot).fixedSize(horizontal: false, vertical: true)
            }
        }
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
            let sources = songs.map { (source: $0.source, name: $0.name) }
            do {
                let covers = try await Task.detached { try exportCovers(sources, to: folder) }.value
                art = covers.isEmpty ? "No artwork was saved, because these songs don't have any yet. Add it in Album Info."
                    : covers.map { "Artwork: " + $0.lastPathComponent + pixels($0) }.joined(separator: "\n")
            } catch { problems.append("The artwork could not be saved: \(error.localizedDescription)") }
            job = nil
            finished = true
        }
    }
}
