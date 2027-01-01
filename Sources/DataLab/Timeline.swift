import DataLabCore
import SwiftUI

/// Where one song sits in the wave view.
private struct Block {
    let song: Song
    let index: Int
    let row: Int
    let x: Double, width: Double
    let duration: Double
    /// Seconds of the side, or of the whole project, before this song.
    let before: Double
}

/// The whole run as waveforms, in one row or with a row for each side.
struct Timeline: View {
    @Bindable var model: Model
    /// Where the mouse is holding the playhead.
    @State private var held: (id: UUID, seconds: Double)?

    private static let tag = 20.0, gap = 4.0
    private var rowHeight: Double {
        model.showsSides ? Look.shared.waves.pick(50, 62, 102) : Look.shared.waves.pick(44, 84, 146)
    }
    private var rows: Int { model.showsSides ? 2 : 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Button("Side A / B") { model.sides.toggle() }
                    .buttonStyle(LabButton(primary: model.showsSides)).fixedSize().disabled(model.songs.count < 2)
                    .explain("Side A / B", "Splits the run into the two sides of a record or tape, with the time of each side. While it is on, Export can make one file for each side.").help("Splits the run into the two sides of a record or tape")
                    .accessibilityAddTraits(model.showsSides ? .isSelected : [])
                if model.showsSides {
                    Picker("Side A ends after", selection: $model.pickedSplit) {
                        Text("Most even split").tag(Int?.none)
                        Divider()
                        ForEach(Array(model.songs.dropLast().enumerated()), id: \.element.id) { index, song in
                            Text(song.name).tag(Int?.some(index + 1))
                        }
                    }
                    .frame(maxWidth: 300, alignment: .leading).font(.system(size: 12)).foregroundStyle(Color.dim)
                    .explain("Where side A ends", "Pick the last song on side A, or leave it on the most even split.")
                }
                Spacer(minLength: 0)
                Button("Hear Next Change") { model.hearCurrentChange() }.buttonStyle(LabButton()).fixedSize()
                    .disabled(!model.canHearChange)
                    .explain("Hear Next Change", "Plays the last 10 seconds of this song straight into the next one, so you can hear how they join.")
                    .help("Plays the last 10 seconds of this song straight into the next one")
                Button(model.comparing ? "Song List" : "Compare") { model.comparing.toggle() }.buttonStyle(LabButton(primary: model.comparing)).fixedSize()
                    .explain(model.comparing ? "Song List" : "Compare", model.comparing ? "Goes back to the list, where you drag songs into order." : "A table of how the songs measure up against each other, with what to fix.")
                    .help("See how the songs measure up against each other")
                WaveSizePicker()
            }
            HStack(alignment: .top, spacing: 12) {
                if model.showsSides {
                    VStack(alignment: .leading, spacing: 0) {
                        SideTime(model: model, side: 0, held: held).frame(height: rowHeight, alignment: .topLeading)
                        SideTime(model: model, side: 1, held: held).frame(height: rowHeight, alignment: .topLeading)
                    }
                    .padding(.top, Self.tag).frame(width: 104, alignment: .leading)
                }
                waves
            }
        }
        .padding(.horizontal, 24).padding(.top, 10)
    }

    private var waves: some View {
        GeometryReader { geo in
            let blocks = blocks(geo.size.width)
            ZStack(alignment: .topLeading) {
                Shapes(blocks: blocks, album: model.albumLUFS, current: model.currentID,
                       labels: blocks.map { model.label($0.index) }, rowHeight: rowHeight)
                    .padding(.top, Self.tag)
                Playhead(model: model, blocks: blocks, held: held, rowHeight: rowHeight, top: Self.tag, width: geo.size.width)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged {
                    held = spot(blocks, $0.location)
                    if let id = held?.id { model.follow(id) }
                }
                .onEnded {
                    if let spot = spot(blocks, $0.location) { model.seek(spot.id, to: spot.seconds) }
                    held = nil
                })
        }
        .frame(height: Self.tag + rowHeight * Double(rows))
        .explain("The whole run", "Every song back to back. Click or drag to jump anywhere, and the song list follows. The time on the playhead counts from the start of the project, or of the side. Blue is quieter than the album average, green matches it, and yellow to red is louder.")
        .accessibilityElement().accessibilityLabel("Timeline of the whole run")
    }

    private func spot(_ blocks: [Block], _ point: CGPoint) -> (id: UUID, seconds: Double)? {
        let row = min(rows - 1, max(0, Int((point.y - Self.tag) / rowHeight)))
        let line = blocks.filter { $0.row == row }
        guard let block = line.last(where: { $0.x <= point.x }) ?? line.first else { return nil }
        let part = min(1, max(0, (point.x - block.x) / block.width))
        return (block.song.id, part * max(0, block.duration - 0.1))
    }

    /// Both sides use one scale, so the longer side is the longer row.
    private func blocks(_ width: Double) -> [Block] {
        let lengths = model.durations
        let lines = model.showsSides ? [0..<model.split, model.split..<lengths.count] : [lengths.indices]
        let scale = lines.map { line -> Double in
            let total = lengths[line].reduce(0, +)
            return total > 0 ? max(1, width - Self.gap * Double(line.count - 1)) / total : .infinity
        }.min() ?? 0
        guard scale.isFinite else { return [] }
        return lines.enumerated().flatMap { row, line -> [Block] in
            var x = 0.0, before = 0.0
            return line.compactMap { index in
                let duration = lengths[index]
                guard duration > 0 else { return nil }
                defer { x += duration * scale + Self.gap; before += duration }
                return Block(song: model.songs[index], index: index, row: row, x: x, width: duration * scale,
                             duration: duration, before: before)
            }
        }
    }
}

/// The waveforms. Apart from the playhead, so they are not redrawn as it moves.
private struct Shapes: View {
    let blocks: [Block]
    let album: Double?
    let current: UUID?
    let labels: [String]
    let rowHeight: Double

    var body: some View {
        let _ = Look.shared.theme   // redraws when the theme changes
        Canvas { context, _ in
            for (block, name) in zip(blocks, labels) {
                guard let analysis = block.song.analysis else { continue }
                let top = Double(block.row) * rowHeight
                var wave = context
                wave.opacity = block.song.id == current || current == nil ? 1 : 0.6
                drawBars(wave, analysis, trim: block.song.trim, album: album, in: CGRect(x: block.x, y: top, width: block.width, height: rowHeight - 18))
                if block.width > 18 {
                    let label = context.resolve(Text(name).font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(block.song.id == current ? Color.ink : .dim))
                    context.draw(label, at: CGPoint(x: block.x + 2, y: top + rowHeight - 3), anchor: .bottomLeading)
                }
            }
        }
    }
}

/// The playhead with its time: into the side when the sides are split, otherwise into the whole project.
private struct Playhead: View {
    let model: Model
    let blocks: [Block]
    let held: (id: UUID, seconds: Double)?
    let rowHeight: Double, top: Double, width: Double

    var body: some View {
        if let id = held?.id ?? model.currentID, let block = blocks.first(where: { $0.song.id == id }) {
            let seconds = held?.seconds ?? model.seconds
            let x = block.x + min(1, seconds / block.duration) * block.width
            let y = top + Double(block.row) * rowHeight
            Rectangle().fill(Color.ink).frame(width: 2, height: rowHeight - 14)
                .offset(x: min(max(0, x - 1), width - 2), y: y - 2)
            Text(clock(block.before + seconds))
                .font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Color.bg)
                .frame(width: 48, height: 16).background(Color.ink, in: RoundedRectangle(cornerRadius: 4))
                .offset(x: min(max(0, x - 24), width - 48), y: y - 18)
        }
    }
}

private struct SideTime: View {
    let model: Model
    let side: Int
    let held: (id: UUID, seconds: Double)?

    var body: some View {
        let line = side == 0 ? 0..<model.split : model.split..<model.songs.count
        let id = held?.id ?? model.currentID
        let at = line.first { model.songs[$0].id == id }
        let total = clock(model.durations[line].reduce(0, +))
        VStack(alignment: .leading, spacing: 1) {
            Text(side == 0 ? "SIDE A" : "SIDE B").font(.label(10)).tracking(1.2).foregroundStyle(Color.faint)
            Text(total).font(.system(size: 17, weight: .semibold, design: .monospaced))
            if let at {
                Text("\(clock(model.durations[line.lowerBound..<at].reduce(0, +) + (held?.seconds ?? model.seconds))) in")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.dim)
            } else {
                Text("\(line.count) \(line.count == 1 ? "song" : "songs")").font(.system(size: 11)).foregroundStyle(Color.faint)
            }
        }
        .explain {
            let gap = model.durations[..<model.split].reduce(0, +) - model.durations[model.split...].reduce(0, +)
            return HelpCard(side == 0 ? "Side A" : "Side B", "The length of this side, and how far into it the playhead is.", now: total,
                            good: "Sides of about the same length. Side \(gap >= 0 ? "A" : "B") is \(clock(abs(gap))) longer now. A 12 inch record at 33 rpm sounds best up to about 20 minutes a side.")
        }
        .accessibilityElement(children: .combine)
    }
}
