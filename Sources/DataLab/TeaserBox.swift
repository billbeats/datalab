import AVFoundation
import DataLabCore
import SwiftUI

/// What the next teasers should be. Kept until the app quits, so the message and site are typed once.
@MainActor @Observable final class TeaserDraft {
    /// One song, or nil for a teaser of every song.
    var picked: UUID?
    /// The song the wave and the preview show when there is one for every song.
    var shownID: UUID?
    var look = TeaserLook.cover
    /// The shapes to make, in this order. There is always at least one.
    private(set) var shapes: [VideoShape] = [.tall]
    /// The one the preview shows.
    var shownShape = VideoShape.tall
    func flip(_ shape: VideoShape) {
        if !shapes.contains(shape) { shapes = [.tall, .square].filter { $0 == shape || shapes.contains($0) }; shownShape = shape }
        else if shapes.count > 1 { shapes.removeAll { $0 == shape }; shownShape = shapes[0] }
    }
    var seconds = 15.0
    var message = "Out Now"
    var site = ""
    /// Set once the window has been used, so "every song" stays picked.
    @ObservationIgnored var used = false
    /// Starts picked by hand.
    private(set) var starts: [UUID: Double] = [:]
    private(set) var maps: [UUID: SongMap] = [:]
    private(set) var failed: [UUID: String] = [:]
    @ObservationIgnored private var reading: Task<Void, Never>?

    /// The songs to make teasers of. Skits are left out unless there is nothing else.
    func songs(_ model: Model) -> [Song] {
        if let one = model.songs.first(where: { $0.id == picked }) { return [one] }
        return model.counted.isEmpty ? model.songs : model.counted
    }
    func shown(_ model: Model) -> Song? { let all = songs(model); return all.first { $0.id == shownID } ?? all.first }

    func part(_ id: UUID) -> TeaserPart? {
        guard let map = maps[id] else { return nil }
        return starts[id].map { map.part(near: $0, seconds: seconds) } ?? map.best(seconds).first
    }
    func setStart(_ id: UUID, _ start: Double) { starts[id] = start }
    /// Goes to the next of the best parts, and around again.
    func nextBest(_ id: UUID) {
        guard let map = maps[id], let now = part(id) else { return }
        let best = map.best(seconds)
        let next = best.firstIndex { abs($0.start - now.start) < 0.2 }.map { ($0 + 1) % best.count } ?? 0
        starts[id] = next == 0 ? nil : best[next].start
    }

    /// Reads the songs that haven't been read yet, several at once.
    func read(_ songs: [Song]) async {
        await reading?.value
        let new = songs.filter { maps[$0.id] == nil && failed[$0.id] == nil }
        guard !new.isEmpty else { return }
        let task = Task {
            _ = await sideBySide(new.map { song in
                let (id, url, bpm) = (song.id, song.url, song.heard?.bpm)
                return { @Sendable in
                    let made = Result { try SongMap(url, bpm: bpm) }
                    DispatchQueue.main.sync { MainActor.assumeIsolated {
                        switch made {
                        case .success(let map): self.maps[id] = map
                        case .failure(let error): self.failed[id] = error.localizedDescription
                        }
                    } }
                }
            })
        }
        reading = task
        await task.value
        reading = nil
    }
    func forget(except songs: [Song]) {
        let ids = Set(songs.map(\.id))
        maps = maps.filter { ids.contains($0.key) }; starts = starts.filter { ids.contains($0.key) }; failed = [:]
        if let picked, !ids.contains(picked) { self.picked = nil }
    }
}

/// Plays just the picked part, apart from the run.
@MainActor @Observable final class PartPlayer {
    private(set) var playing = false
    @ObservationIgnored private var sound: AVAudioPlayer?
    @ObservationIgnored private var ending: Task<Void, Never>?
    @ObservationIgnored private var start = 0.0
    /// Seconds into the part.
    var seconds: Double { max(0, (sound?.currentTime ?? start) - start) }

    func play(_ url: URL, _ part: TeaserPart) {
        stop()
        guard let new = try? AVAudioPlayer(contentsOf: url) else { return }
        if ProcessInfo.processInfo.environment["DATALAB_MUTE"] != nil { new.volume = 0 }
        start = part.start
        new.currentTime = part.start
        guard new.play() else { return }
        (sound, playing) = (new, true)
        let fall = min(0.7, part.length / 4)
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(part.length - fall))
            guard !Task.isCancelled else { return }
            new.setVolume(0, fadeDuration: fall)
            try? await Task.sleep(for: .seconds(fall))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }
    func stop() {
        ending?.cancel(); sound?.stop()
        (ending, sound, playing) = (nil, nil, false)
    }
}

/// A few choices side by side.
struct Chips<Value: Hashable>: View {
    let values: [Value]
    @Binding var picked: Value
    let name: (Value) -> String
    var body: some View {
        HStack(spacing: 6) {
            ForEach(values, id: \.self) { value in
                Button { picked = value } label: {
                    Text(name(value)).padding(.horizontal, 10).padding(.vertical, 4)
                        .foregroundStyle(picked == value ? Color.accent : .dim)
                        .background(Color.row, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(picked == value ? Color.accent : .line))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(picked == value ? .isSelected : [])
            }
        }
    }
}

/// The teaser's choices in the export window.
struct TeaserBox: View {
    let model: Model
    @Bindable var draft: TeaserDraft
    let player: PartPlayer
    /// Where the part is while it is dragged.
    @State private var held: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            row("Song") {
                Picker("Song", selection: $draft.picked) {
                    let skits = model.counted.count < model.songs.count && !model.counted.isEmpty
                    Text("One for every song (\(model.counted.isEmpty ? model.songs.count : model.counted.count))" + (skits ? ", skits left out" : "")).tag(UUID?.none)
                    Divider()
                    ForEach(model.songs) { Text(model.title($0)).tag(UUID?.some($0.id)) }
                }
                .labelsHidden().frame(maxWidth: 300, alignment: .leading)
            }
            row("Look") { Chips(values: TeaserLook.allCases, picked: $draft.look) { $0.rawValue } }
            row("Shape") {
                ForEach([VideoShape.tall, .square]) { shape in
                    let on = draft.shapes.contains(shape)
                    Toggle(isOn: Binding(get: { on }, set: { _ in draft.flip(shape) })) { Text(shape.rawValue) }
                        .toggleStyle(.checkbox).disabled(on && draft.shapes.count == 1).padding(.trailing, 8)
                }
                Text(draft.shapes.count > 1 ? "Makes one of each." : draft.shapes == [.tall] ? "For TikTok, Reels and Shorts." : "For feed posts.").font(.system(size: 12)).foregroundStyle(Color.dim)
            }
            row("Length") { Chips(values: [15.0, 30, 60], picked: $draft.seconds) { "\(Int($0)) sec" } }
            row("Message") {
                field("Out Now", $draft.message, most: 40)
                ForEach(["Out Now", "Coming Soon"], id: \.self) { words in
                    Button(words) { draft.message = words }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(draft.message == words ? Color.accent : .dim).fixedSize()
                }
            }
            row("Site") { field("yoursite.com", $draft.site, most: 60) }
            if let song = draft.shown(model) { wave(song) }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .onChange(of: draft.seconds) { player.stop() }
        .onChange(of: draft.shown(model)?.id) { player.stop(); held = nil }
    }

    private func row(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) { Text(name).fontWeight(.semibold).frame(width: 62, alignment: .leading); content(); Spacer(minLength: 0) }
    }
    private func field(_ prompt: String, _ text: Binding<String>, most: Int) -> some View {
        TextField(prompt, text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String($0.prefix(most)) }), prompt: Text(prompt))
            .labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 200)
    }

    @ViewBuilder private func wave(_ song: Song) -> some View {
        let songs = draft.songs(model), at = songs.firstIndex { $0.id == song.id } ?? 0, part = draft.part(song.id)
        HStack(spacing: 8) {
            Button { play(song, part) } label: { Image(systemName: player.playing ? "stop.fill" : "play.fill").frame(width: 12) }
                .buttonStyle(LabButton()).disabled(part == nil).help("Plays only this part").accessibilityLabel(player.playing ? "Stop" : "Play this part")
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title(song)).fontWeight(.semibold).lineLimit(1)
                Text(held.map { "From \(clock($0))" } ?? part.map { "\(clock($0.start)) to \(clock($0.start + $0.length)), \(Int($0.length.rounded())) seconds" }
                     ?? draft.failed[song.id].map { "Could not be read: \($0)" } ?? "Finding the best part…")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("Next Best") { player.stop(); draft.nextBest(song.id) }.buttonStyle(LabButton()).disabled(part == nil).fixedSize()
                .help("Tries the next of the three best parts")
            if songs.count > 1 {
                Button { draft.shownID = songs[at - 1].id } label: { Image(systemName: "chevron.left") }.buttonStyle(LabButton()).disabled(at == 0).accessibilityLabel("Previous song")
                Button { draft.shownID = songs[at + 1].id } label: { Image(systemName: "chevron.right") }.buttonStyle(LabButton()).disabled(at + 1 >= songs.count).accessibilityLabel("Next song")
            }
        }
        .padding(.top, 4)
        GeometryReader { geo in
            if let analysis = song.analysis {
                let long = max(0.1, analysis.duration), wide = geo.size.width
                let from = held ?? part?.start ?? 0, size = part?.length ?? 0
                ZStack(alignment: .topLeading) {
                    HeatWave(analysis: analysis, trim: part == nil ? nil : from...(from + size), album: model.albumLUFS)
                    if part != nil {
                        RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accent, lineWidth: 2)
                            .frame(width: max(6, size / long * wide)).offset(x: from / long * wide)
                    }
                    if player.playing, let part {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                            Rectangle().fill(Color.ink).frame(width: 1.5).offset(x: (part.start + player.seconds) / long * wide)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard part != nil else { return }
                        player.stop()
                        // A press outside the part brings its middle there; inside, it slides from where it is.
                        let at = drag.startLocation.x / wide * long, began = part!.start
                        let grip = at >= began && at <= began + size ? at - began : size / 2
                        held = max(0, min(long - size, drag.location.x / wide * long - grip))
                    }
                    .onEnded { _ in if let held { draft.setStart(song.id, held) }; held = nil })
                .accessibilityElement().accessibilityLabel("The part used").accessibilityValue(clock(from))
                .accessibilityAdjustableAction { way in draft.setStart(song.id, max(0, from + (way == .increment ? 2 : -2))) }
            }
        }
        .frame(height: 54).background(Color.inset, in: RoundedRectangle(cornerRadius: 6)).help("Drag to use another part. It lands on the nearest beat.")
    }

    private func play(_ song: Song, _ part: TeaserPart?) {
        if player.playing { return player.stop() }
        if model.isPlaying { model.player.toggle() }
        if let part { player.play(song.url, part) }
    }
}

/// The teaser as it will look, moving while its part plays.
struct TeaserScreen: View {
    let model: Model
    let draft: TeaserDraft
    let player: PartPlayer
    @State private var preview: TeaserPreview?
    private static let wide = 180.0
    private var high: Double { draft.shownShape == .tall ? Self.wide * 16 / 9 : Self.wide }

    private struct Want: Equatable { var id: UUID?, part: TeaserPart?, look: TeaserLook, shape: VideoShape, words: TeaserWords }
    private var want: Want {
        let song = draft.shown(model)
        return Want(id: song?.id, part: song.flatMap { draft.part($0.id) }, look: draft.look, shape: draft.shownShape, words: song.map { model.teaserWords($0) } ?? TeaserWords(title: "", artist: "", album: "", message: "", site: ""))
    }

    var body: some View {
        VStack(spacing: 8) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.playing)) { _ in
                // Standing still, it shows the moment everything has landed.
                if let image = preview?.frame(player.playing ? player.seconds : 1.2, width: Int(Self.wide * 2)) {
                    Image(decorative: image, scale: 2).resizable().scaledToFit()
                } else { Color.inset }
            }
            .frame(width: Self.wide, height: high).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
            .accessibilityElement().accessibilityLabel("Preview of the teaser")
            if draft.shapes.count > 1 { Chips(values: draft.shapes, picked: Bindable(draft).shownShape) { $0.rawValue }.accessibilityLabel("Shape in the preview") }
            Text("Press play to see it move.").font(.system(size: 12)).foregroundStyle(Color.dim)
        }
        .task(id: want) {
            let want = want
            guard let part = want.part, let song = model.songs.first(where: { $0.id == want.id }), let map = draft.maps[song.id] else { preview = nil; return }
            // Waits for a pause in the typing.
            if preview != nil { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled else { return }
            let url = song.url
            let made = await Task.detached(priority: .userInitiated) { TeaserPreview(map, part: part, look: want.look, shape: want.shape, words: want.words, cover: try? SongInfo.read(url).cover) }.value
            if !Task.isCancelled { preview = made }
        }
    }
}

extension Model {
    func teaserWords(_ song: Song) -> TeaserWords {
        let own = song.savedNames?[.artist] ?? ""
        return TeaserWords(title: title(song), artist: (own.isEmpty ? name(.artist) : own).trimmingCharacters(in: .whitespacesAndNewlines),
                           album: name(.album).trimmingCharacters(in: .whitespacesAndNewlines), message: teaser.message, site: teaser.site)
    }
}
