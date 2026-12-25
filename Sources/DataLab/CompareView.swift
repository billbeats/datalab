import DataLabCore
import SwiftUI

/// How the songs measure up against each other, with MasterLab's checks.
struct CompareView: View {
    let model: Model
    @State private var width = 0.0
    /// The columns draw closer in a small window, so the song names stay readable.
    private var number: CGFloat { width < 1060 ? 50 : 62 }
    private static let box: CGFloat = 32

    var body: some View {
        let middle = model.middle
        let notes = Dictionary(model.songs.compactMap { song in song.analysis.map { (song.id, song.skit ? [] : mixNotes($0.mix, against: middle ?? Mix())) } },
                               uniquingKeysWith: { first, _ in first })
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                heads
                ForEach(Array(model.songs.enumerated()), id: \.element.id) { index, song in
                    row(model.label(index), song, middle, notes[song.id] ?? [])
                }
                if let middle { middleRow(middle) }
                Text("WHAT STANDS OUT").font(.label(11, .semibold)).tracking(1.2).foregroundStyle(Color.faint).padding(.top, 14)
                    .explain("What stands out", "Everything worth a look, song by song, with what to do about it. A red dot is far out, an amber one a little.")
                if model.songs.contains(where: { $0.analysis == nil }) {
                    Text("Still measuring…").foregroundStyle(Color.dim)
                } else {
                    // A peak note on most of the songs is about the album, so it is said once.
                    let peaks = model.songs.filter { song in notes[song.id]?.contains { $0.about == .truePeak } == true }
                    let shared = peaks.count > 2 && peaks.count * 2 > model.counted.count
                    let shown = notes.mapValues { $0.filter { !shared || $0.about != .truePeak } }
                    if shared {
                        let top = peaks.compactMap { $0.analysis?.mix.truePeak }.max() ?? 0
                        line(top > 0, "\(peaks.count) of \(model.counted.count) songs peak above -1 dBTP, the highest at \(String(format: "%+.1f", top)). They may clip once they are made into MP3s or streamed. A limiter ceiling of -1 dBTP avoids that.")
                    }
                    let odd = model.songs.filter { !(shown[$0.id] ?? []).isEmpty }
                    if odd.isEmpty, !shared { Text("Nothing. The songs sit well together.").foregroundStyle(Color.dim) }
                    ForEach(odd) { song in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.name).fontWeight(.semibold)
                            ForEach(Array((shown[song.id] ?? []).enumerated()), id: \.offset) { _, note in line(note.serious, note.text) }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .font(.system(size: 13)).padding(.horizontal, 24).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    }

    private func line(_ serious: Bool, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(serious ? Color.veryHot : .hot).frame(width: 6, height: 6).accessibilityLabel(serious ? "Far out" : "A little out")
            Text(text).foregroundStyle(Color.dim).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var heads: some View {
        HStack(spacing: 4) {
            Text("Song").frame(maxWidth: .infinity, alignment: .leading)
            head("Loudness", .loudness, "Loudness of the whole song, in LUFS")
            head("Peak", .truePeak, "Highest true peak, in dBTP. Above -1 it may clip once it is made into an MP3 or streamed.")
            head("Punch", .punch, "How far the peaks stand above the loudest 3 seconds, in dB. Lower is more squashed.")
            head("Range", .range, "How far the quiet and loud parts are apart, in LU")
            head("Width", .width, "Stereo width: the sides against the middle, in dB. Higher is wider.")
            ForEach(Band.allCases, id: \.self) { band in
                head(band.name, .band(band), "\(Int(band.hz.lowerBound)) to \(Int(band.hz.upperBound)) Hz, in dB above or below the middle of the list")
            }
            Text("Skit").frame(width: Self.box).explain("Skit", Self.boxHelp + ".").help(Self.boxHelp)
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.faint).padding(.horizontal, 12)
    }
    private func head(_ text: String, _ about: MixNote.About, _ help: String) -> some View {
        Text(text).lineLimit(1).minimumScaleFactor(0.8).frame(width: number).explain { .heading(about, model.middle) }.help(help)
    }

    private func row(_ label: String, _ song: Song, _ middle: Mix?, _ notes: [MixNote]) -> some View {
        let current = model.currentID == song.id, playing = current && model.isPlaying
        return HStack(spacing: 4) {
            Button { if current { model.player.toggle() } else { model.player.play(song.id) } } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 24, height: 24)
            }
            .buttonStyle(.plain).foregroundStyle(current ? Color.accent : .dim).accessibilityLabel(playing ? "Pause \(song.name)" : "Play \(song.name)")
            .explain("Play this song", "Plays or pauses it. The run goes on with the next song after it.", live: true)
            Text(label).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Color.faint).frame(width: 26, alignment: .trailing)
            HStack(spacing: 8) {
                Text(song.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(song.name)
                if song.skit { SkitTag(size: 11) }
            }
            .padding(.leading, 6).frame(maxWidth: .infinity, alignment: .leading)
            if let mix = song.analysis?.mix {
                cell(song, mix.loudness, .loudness, middle?.loudness, notes)
                cell(song, mix.truePeak, .truePeak, nil, notes)
                cell(song, mix.punch, .punch, middle?.punch, notes)
                cell(song, mix.range, .range, middle?.range, notes)
                cell(song, mix.width, .width, middle?.width, notes)
                ForEach(Band.allCases, id: \.self) { band in
                    let rest = middle?.bands[band.rawValue]
                    cell(song, mix.bands[band.rawValue].flatMap { v in rest.map { v - $0 } }, .band(band), 0, notes, sign: true)
                }
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Measuring")
            }
            skitBox(song)
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(Color.row, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(current ? Color.accent : .line))
        .explain(song.name, "One song against the rest of the list. Blue is lower than the others, amber and red are higher or need a look. Point at a number to see where it should be.")
    }

    private static let boxHelp = "Check a skit or the like to leave it out of the album average and the middle of the list"
    private func skitBox(_ song: Song) -> some View {
        Button { model.flipSkit([song.id]) } label: {
            Image(systemName: song.skit ? "checkmark.square.fill" : "square").font(.system(size: 14, weight: .medium))
                .frame(width: Self.box, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(song.skit ? Color.accent : .faint).explain("Skit", Self.boxHelp + ".").help(Self.boxHelp)
        .accessibilityLabel("Skit, \(song.name)").accessibilityValue(song.skit ? "Checked" : "Not checked")
    }

    /// Amber or red when a reading stands out high, blue when it stands out low.
    private func cell(_ song: Song, _ value: Double?, _ about: MixNote.About, _ rest: Double?, _ notes: [MixNote], sign: Bool = false) -> some View {
        let note = notes.first { $0.about == about }
        let low = note != nil && value != nil && rest != nil && value! < rest!
        let color: Color = note == nil ? .ink : low ? .quiet : note!.serious ? .veryHot : .hot
        let text = value.map { abs($0) < 0.05 ? "0.0" : String(format: sign ? "%+.1f" : "%.1f", $0) } ?? "–"
        return Text(text).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(color)
            .frame(width: number, height: 26)
            .background(note == nil ? .clear : color.opacity(note!.serious ? 0.22 : 0.1), in: RoundedRectangle(cornerRadius: 5))
            .explain { .reading(about, song, model.middle, now: text) }
            .help(note?.text ?? "")
    }

    private func middleRow(_ middle: Mix) -> some View {
        HStack(spacing: 4) {
            Text("Middle of the list").frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array([middle.loudness, middle.truePeak, middle.punch, middle.range, middle.width].enumerated()), id: \.offset) { _, value in
                Text(value.map { String(format: "%.1f", $0) } ?? "–").font(.system(size: 12, design: .monospaced)).frame(width: number)
            }
            Color.clear.frame(width: (number + 4) * 6 + Self.box, height: 1)
        }
        .font(.system(size: 12)).foregroundStyle(Color.faint).padding(.horizontal, 12).frame(height: 28)
        .explain("Middle of the list", "The middle value of each column. Every song is compared with this, because one odd song can't pull it off the way it would an average.")
    }
}
