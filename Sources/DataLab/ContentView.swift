import DataLabCore
import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct LabButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(primary ? Color.onAccent : .ink)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(primary ? Color.accent : .panel2, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(primary ? Color.accent : .line))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

/// Mirrored bars, taller where the song is louder and colored by how loud that moment is against the album.
/// The scale is the same for every song. What is trimmed off is left without color.
func drawBars(_ context: GraphicsContext, _ song: SongAnalysis, trim: ClosedRange<Double>?, album: Double?, in rect: CGRect) {
    let count = max(1, Int(rect.width / 3)), shape = song.shape
    guard !shape.isEmpty else { return }
    var paths: [Int: Path] = [:]
    for i in 0..<count {
        let from = i * shape.count / count, part = from..<min(shape.count, max(from + 1, (i + 1) * shape.count / count))
        let level = shape[part].reduce(0) { $0 + pow(10, $1 / 20) } / Double(part.count)
        let h = max(2, min(1, level / 0.42) * rect.height)
        let time = (Double(i) + 0.5) / Double(count) * song.duration
        // Colors go in steps of a quarter LU, so each color is filled once.
        let over = song.around[part].max()! - (album ?? song.integrated ?? 0)
        let step = trim?.contains(time) == false ? Int.min : Int((max(-8, min(4, over)) * 4).rounded())
        paths[step, default: Path()].addRect(CGRect(x: rect.minX + Double(i) * 3, y: rect.midY - h / 2, width: 2, height: h))
    }
    for (step, path) in paths { context.fill(path, with: .color(step == .min ? .faint.opacity(0.35) : .heat(Double(step) / 4))) }
}

struct HeatWave: View {
    let analysis: SongAnalysis
    let trim: ClosedRange<Double>?
    let album: Double?
    var body: some View {
        let _ = Look.shared.theme   // redraws when the theme changes
        Canvas { context, size in drawBars(context, analysis, trim: trim, album: album, in: CGRect(origin: .zero, size: size)) }
    }
}

/// Turns off the system's blue row highlight; rows draw their own.
struct PlainSelection: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                var view = self?.superview
                while let v = view, !(v is NSTableView) { view = v.superview }
                (view as? NSTableView)?.selectionHighlightStyle = .none
            }
        }
    }
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) {}
}

func clock(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
func level(_ value: Double) -> String { value <= -70 ? "–" : String(format: "%.1f", value) }

/// Green within 1 LU of the rest, then amber and red when louder, blue when quieter.
func matchColor(_ delta: Double) -> Color {
    if abs(delta) <= 1 { return .even }
    return delta < 0 ? .quiet : (delta <= 2 ? .hot : .veryHot)
}

struct ContentView: View {
    @Bindable var model: Model
    @State private var dropping = false
    @State private var droppingCover = false
    /// Where the rows start and end. A scroll bar makes them narrower, and the column names have to follow.
    @State private var rowSpan: ClosedRange<Double>?
    @FocusState private var focus: TagField?
    /// How tall the boxes for the names came out. macOS now and then gives the album the artist's height, which cuts it off.
    @State private var nameHeights: [TagField: Double] = [:]
    @State private var remade = 0
    /// A genre picked from the menu that would replace different ones, waiting for a yes.
    @State private var newGenre: String?

    var body: some View {
        VStack(spacing: 0) {
          VStack(spacing: 0) {
            header
            Divider().overlay(Color.line)
            if model.songs.isEmpty { empty } else {
                if model.comparing { CompareView(model: model) } else {
                    GeometryReader { geo in
                        let width = DetailPanel.fit(model.detailWidth, geo.size.width)
                        HStack(spacing: 0) {
                            VStack(spacing: 0) {
                                let columns = !model.detail ? nil : SongRow.columns(geo.size.width - width - 18)
                                heads(columns, wave: SongRow.wave(geo.size.width - 284))
                                songList(columns, wave: SongRow.wave(geo.size.width - 284))   // less the meters
                            }
                            .coordinateSpace(.named("songs"))
                            DetailHandle(model: model, total: geo.size.width)
                            if model.detail { DetailPanel(model: model).frame(width: width) } else { MeterPanel(model: model) }
                        }
                    }
                }
                Divider().overlay(Color.line)
                Timeline(model: model).padding(.bottom, 10)
            }
            UpdateBar()
            if let notice = model.notice {
                HStack {
                    Text(notice)
                    Spacer()
                    Button("Dismiss") { model.notice = nil }.buttonStyle(.borderless)
                }
                .font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 8)
                .background(Color.panel2)
            }
          }
          .overlay { CoverView(model: model) }
          .overlay { LegendLayer() }
            Divider().overlay(Color.line)
            Transport(model: model)
        }
        .background(Color.bg.onTapGesture { focus = nil }).foregroundStyle(Color.ink).tint(.accent)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { load($0, at: nil); return true }
        .sheet(item: $model.editing) { InfoSheet(model: model, song: $0) }
        .sheet(isPresented: $model.albumInfo) { AlbumSheet(model: model) }
        .sheet(isPresented: $model.numbering) { NumberSheet(model: model) }
        .sheet(isPresented: $model.exporting) { ExportSheet(model: model) }
        .fontWeight(Look.shared.theme == .highContrast ? .semibold : nil)
        .overlay { HelpLayer() }
        .overlay { ThemeSplash() }
        .onChange(of: Help.shared.on) { if Help.shared.on { focus = nil; model.showingCover = false; Look.shared.legend = false } }
        .onChange(of: Look.shared.legend) { if Look.shared.legend { focus = nil; model.showingCover = false } }
        .onChange(of: model.busy) { if model.busy { Help.shared.stop() } }
        .overlay { if dropping { Rectangle().strokeBorder(Color.accent, lineWidth: 2).allowsHitTesting(false) } }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            cover.frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                name(.album, "Album name", .head(44, .heavy), Look.shared.theme == .standard ? .ink : .accent)
                name(.artist, "Artist name", .head(24, .medium), .dim)
                HStack(spacing: 6) {
                    small(.genre, "Genre", width: 170)
                    small(.year, "Year", width: 62)
                }
                .padding(.top, 5)
                .confirmationDialog("Make every song \(newGenre ?? "")?", isPresented: Binding(get: { newGenre != nil }, set: { if !$0 { newGenre = nil } }), presenting: newGenre) { picked in
                    Button("Change Every Song") { setGenre(picked) }
                } message: { _ in Text("These songs have different genres now. This replaces them in the files.") }
            }
            VStack(alignment: .trailing, spacing: 12) {
              HStack(spacing: 6) {
                if !model.undoNumbering.isEmpty { Button("Undo Numbering") { model.open { model.undoNumbers() } }.explain("Undo Numbering", "Gives the files back the names they had before they were numbered.") }
                Button(model.comparing ? "Song List" : "Compare") { model.comparing.toggle() }.disabled(model.songs.isEmpty)
                    .explain(model.comparing ? "Song List" : "Compare", model.comparing ? "Goes back to the list, where you drag songs into order." : "A table of how the songs measure up against each other, with what to fix.")
                    .help("See how the songs measure up against each other")
                Button("Album Info…") { model.open { model.albumInfo = true } }.disabled(model.songs.isEmpty)
                    .explain("Album Info", "Fills in the same artist, album, year and so on for every song at once, and saves it into the files.")
                Button("Number Files…") { model.open { model.numbering = true } }.disabled(model.songs.isEmpty)
                    .explain("Number Files", "Puts each song's place at the start of its file name, in the order of the list.")
                Button("Export…") { model.open { model.exporting = true } }.disabled(model.songs.isEmpty)
                    .explain("Export", "Makes copies as MP3 or WAV in a new folder, with the info and artwork. It can also join all the songs into one file, or one for each side when Side A / B is on, make a YouTube video and upload it as Private, or make short tall or square teasers for social media. Your own files stay as they are.")
                HelpButton()
            }
              .buttonStyle(LabButton()).fixedSize()
              if !model.songs.isEmpty { albumLoudness }
            }
            .padding(.top, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24).padding(.vertical, 10)
        .onChange(of: focus) { old, new in
            model.typing = new != nil
            if let old { model.commit(old) }
        }
        .onChange(of: model.busy) { if model.editing != nil || model.albumInfo || model.numbering || model.exporting { focus = nil } }
    }

    private var albumLoudness: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("ALBUM AVERAGE").font(.label(11)).tracking(1.2).foregroundStyle(Color.faint)
            Text(model.measuring ? "…" : model.albumLUFS.map(level) ?? "–").font(.system(size: 24, weight: .semibold, design: .monospaced))
            let counted = model.counted.count, all = model.songs.count
            Text(counted == all ? "LUFS" : "LUFS, \(counted) of \(all) songs").font(.system(size: 12)).foregroundStyle(Color.faint)
        }
        .fixedSize().explain { .album(model) }.help("The loudness of the songs played as one album. Songs marked [skit] are left out.").accessibilityElement(children: .combine)
    }

    /// The album cover. Click it to see it large, or to add one when there is none. A picture dropped on it goes into every song.
    private var cover: some View {
        Button {
            if model.cover != nil { focus = nil; model.showingCover.toggle() } else if let url = chooseCover() { model.setCover(url) }
        } label: {
            Group {
                if let image = model.cover {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                } else {
                    Text(model.coversDiffer ? "Different covers" : "Album cover").font(.system(size: 12, weight: .medium))
                        .multilineTextAlignment(.center).foregroundStyle(Color.ghost).padding(8)
                }
            }
            .frame(width: 92, height: 92).background(Color.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(droppingCover ? Color.accent : .line, lineWidth: droppingCover ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(model.songs.isEmpty)
        .contextMenu { if !model.songs.isEmpty { ChangeCover(model: model) } }
        .onDrop(of: [.fileURL], isTargeted: $droppingCover) { providers in
            Task { @MainActor in
                let urls = await files(providers)
                // Songs dropped here still go in the list.
                if let picture = urls.first(where: { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }), !model.songs.isEmpty {
                    model.setCover(picture)
                } else { model.add(urls) }
            }
            return true
        }
        .explain("Album cover", model.cover == nil ? "Click it or drop a picture on it to save the cover into every song." : "Click to see it large. Right-click to change it.")
        .help(model.cover == nil ? "Click or drop a picture here to save it into every song." : "Click to see it large. Right-click to change it.")
        .accessibilityLabel(model.cover == nil ? "Add album cover" : "Show album cover")
    }

    /// A name at the top. Return or clicking away saves it into every song; Escape puts it back.
    private func name(_ field: TagField, _ prompt: String, _ font: Font, _ color: Color) -> some View {
        let look = Look.shared.theme, styled = look != .standard
        return TextField(prompt, text: Binding(get: { model.name(field) }, set: { model.type(field, $0) }),
                  prompt: Text(""))
            // No line limit here: it draws text in this font above its box.
            .textFieldStyle(.plain).font(font).foregroundStyle(focus == field ? Color.ink : .clear)
            .background(alignment: .leading) {
                if focus != field, !model.name(field).isEmpty {
                    // Drawn apart from the box, so a box of the wrong height can't cut it off.
                    // Themes show the names in capitals. The saved name keeps its own.
                    Text(!styled || (look == .terminal && field == .album) ? model.name(field) : model.name(field).uppercased())
                        .font(font).tracking(styled && field == .artist ? 1.2 : 0).foregroundStyle(color).lineLimit(1).padding(.leading, 2)
                        .shadow(color: field == .album ? look.glow.color : .clear, radius: look.glow.radius, x: look.glow.x)
                        .accessibilityHidden(true)
                }
                if model.name(field).isEmpty {
                    Text(model.differs(field) ? "Different \(field.label.lowercased())s" : prompt)
                        .font(font).foregroundStyle(Color.ghost).lineLimit(1).padding(.leading, 2).accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: Double.self) { $0.size.height } action: { tall in
                nameHeights[field] = tall
                if focus == nil, remade < 20, let album = nameHeights[.album], let artist = nameHeights[.artist], album < artist * 1.3 {
                    nameHeights = [:]; remade += 1
                }
            }
            .id("\(look) \(remade)")   // made again for each theme, or the box keeps the height of the last font
            .frame(height: field == .album ? 60 : 33)
            .focused($focus, equals: field)
            .onSubmit { model.commit(field, everywhere: true); focus = nil }
            .onExitCommand { model.stopTyping(); focus = nil }
            .padding(.horizontal, 6)
            .background(focus == field ? Color.inset : .clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focus == field ? Color.accent : .clear))
            .padding(.leading, -7)
            .disabled(model.songs.isEmpty)
            .explain(prompt, "Click to edit it. Return saves it into every song. It is blank when the files don't have one.")
            .help("Click to edit. Return saves it into every song.")
            .accessibilityLabel(prompt)
    }

    /// The genre and year, in small boxes under the names. They save the same way.
    private func small(_ field: TagField, _ prompt: String, width: Double) -> some View {
        HStack(spacing: 4) {
            TextField(prompt, text: Binding(get: { model.name(field) }, set: { model.type(field, $0) }),
                      prompt: Text(model.differs(field) ? field == .genre ? "Different genres" : "Differs" : prompt).foregroundStyle(Color.ghost))
                .textFieldStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(focus == field ? Color.ink : .dim)
                .focused($focus, equals: field)
                .onSubmit { model.commit(field, everywhere: true); focus = nil }
                .onExitCommand { model.stopTyping(); focus = nil }
                .accessibilityLabel(prompt)
            if field == .genre { genreMenu }
        }
        .padding(.leading, 8).padding(.trailing, field == .genre ? 4 : 8).frame(width: width, height: 26)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focus == field ? Color.accent : .line))
        .disabled(model.songs.isEmpty)
        .explain(prompt, field == .genre ? "Type a genre, or pick one from the arrow. It is saved into every song." : "Type a year. Return saves it into every song.")
        .help(field == .genre ? "Type a genre or pick one. It is saved into every song." : "Type a year. Return saves it into every song.")
    }

    private var genreMenu: some View {
        Menu {
            Picker("Genre", selection: Binding(get: { model.name(.genre) }, set: { picked in
                pick(picked)
            })) { ForEach(model.genres, id: \.self) { Text($0).tag($0) } }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.dim).frame(width: 20, height: 22).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Pick a genre")
    }
    private func pick(_ genre: String) {
        model.stopTyping(); focus = nil   // what was half typed gives way to the pick
        if model.differs(.genre) { newGenre = genre } else { setGenre(genre) }
    }
    private func setGenre(_ genre: String) { model.type(.genre, genre); model.commit(.genre, everywhere: true) }

    private var empty: some View {
        VStack(spacing: 14) {
            Text("Drop your songs here").font(.head(28, .bold))
            Text("MP3 or WAV. Drag them into order, then press Space to hear the run.")
                .font(.system(size: 13)).foregroundStyle(Color.dim)
            Button("Choose Files…") { addSongs(model) }.buttonStyle(LabButton(primary: true))
        }
        .frame(maxWidth: 640, maxHeight: 320)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(dropping ? Color.accent : .line,
                                                                 style: StrokeStyle(lineWidth: 2, dash: [7, 6])))
        .explain("Song list", "Drop MP3 or WAV files or a folder here to start.")
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The names of the columns, on the same lines as the figures in the rows.
    private func heads(_ columns: [SongRow.Column]?, wave: Double) -> some View {
        HStack(spacing: SongRow.gap) {
            Text("SONG").frame(maxWidth: .infinity, alignment: .leading)
            if let columns {
                ForEach(columns, id: \.self) { column in head(column.rawValue, SongRow.columnWidth, column.help, column == .gain ? HelpCard.gainHead : .heading(column.about, model.middle)) }
            } else {
                Color.clear.frame(width: wave, height: 1)
                HStack(spacing: 4) {
                    head("BPM", 46, "Tempo", .bpm)
                    Text("KEY").frame(width: 36, alignment: .leading).explain { .key }
                }
                if model.typicalLUFS != nil { head("DIFF", 42, "Louder or quieter than the middle of the list, in LU", .diffHead) }
                head("LUFS", 42, "Loudness of the whole song", .heading(.loudness, model.middle))
                head("TIME", 36, "Length", HelpCard("Time", "The length of the song."))
            }
        }
        .font(.label(10)).tracking(1.2).lineLimit(1).foregroundStyle(Color.faint)
        .padding(.horizontal, 12).frame(width: rowSpan.map { $0.upperBound - $0.lowerBound })
        .padding(.leading, rowSpan?.lowerBound ?? 10).frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8).padding(.bottom, 2)
    }
    private func head(_ name: String, _ width: Double, _ help: String, _ card: @autoclosure @escaping () -> HelpCard) -> some View {
        // Letter spacing also leaves a gap after the last letter, which is taken back here.
        Text(name).fixedSize().padding(.trailing, -1.2).frame(width: width, alignment: .trailing).explain(card).help(help)
    }

    private func songList(_ columns: [SongRow.Column]?, wave: Double) -> some View {
        let typical = model.typicalLUFS, album = model.albumLUFS, middle = columns == nil ? nil : model.middle
        return ScrollViewReader { list in
          List(selection: $model.selection) {
            ForEach(Array(model.songs.enumerated()), id: \.element.id) { index, song in
                SongRow(model: model, label: model.label(index), song: song, typical: typical, album: album, middle: middle, columns: columns, waveWidth: wave,
                        isCurrent: model.currentID == song.id, isSelected: model.selection.contains(song.id),
                        isPlaying: model.isPlaying && model.currentID == song.id,
                        edit: { model.edit(song.id) }) {
                    if model.currentID == song.id { model.player.toggle() } else { model.player.play(song.id) }
                }
                .background(PlainSelection())
                .onGeometryChange(for: ClosedRange<Double>.self) { geo in
                    let row = geo.frame(in: .named("songs"))
                    return row.minX...max(row.minX, row.maxX)
                } action: { if $0.upperBound > $0.lowerBound, rowSpan != $0 { rowSpan = $0 } }
                .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 8))
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            .onMove { model.move($0, $1) }
            .onInsert(of: [.fileURL]) { index, providers in load(providers, at: index) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.never)
        .contextMenu(forSelectionType: UUID.self) { ids in
            if ids.count == 1, let song = model.songs.first(where: { ids.contains($0.id) }) {
                Button("Play") { model.player.play(song.id) }
                Button("Show Song Detail") { model.selection = [song.id]; model.detail = true }
                Button("Rename or Edit Info…") { model.edit(song.id) }
                Button("Hear Change into Next Song") { model.hearChange(from: song) }
                    .disabled(model.songs.last?.id == song.id)
            }
            if !ids.isEmpty {
                Button(model.skitTitle(ids)) { model.flipSkit(ids) }
            }
            if !ids.isEmpty { Button("Remove from List") { model.remove(ids) } }
        } primaryAction: { ids in
            if let id = ids.first { model.player.play(id) }
        }
        .onDeleteCommand { model.remove(model.selection) }
        .onChange(of: model.follows) { if let id = model.selection.first { list.scrollTo(id) } }
        }
    }

    private func load(_ providers: [NSItemProvider], at index: Int?) {
        Task { @MainActor in model.add(await files(providers), at: index) }
    }

    private func files(_ providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            let url: URL? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
            }
            if let url { urls.append(url) }
        }
        return urls
    }
}

/// The small red mark on a song that is left out of the album average.
struct SkitTag: View {
    let size: Double
    var body: some View {
        Text("[skit]").font(.system(size: size, weight: .semibold)).foregroundStyle(Color.veryHot).fixedSize()
            .explain("Skit", "This song is left out of the album average and isn't held against the others. Right-click the song to put it back.")
            .help("Left out of the album average")
    }
}

/// The heat wave in a song's row. Click or drag in it to move the playhead, the same as in the bottom waves.
private struct RowWave: View {
    let model: Model
    let song: Song
    let analysis: SongAnalysis
    let album: Double?
    let strength: Double
    let isCurrent: Bool
    /// Where the mouse is holding the playhead.
    @State private var held: Double?

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width, length = analysis.duration
            ZStack(alignment: .topLeading) {
                HeatWave(analysis: analysis, trim: song.trim, album: album).opacity(strength)
                if held != nil || isCurrent { WavePlayhead(model: model, held: held, length: length) }
            }
            .contentShape(Rectangle())
            // Before the list's own drag, which moves songs. The rest of the row still does that.
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .onChanged { held = time($0.location.x, wide, length) }
                .onEnded { model.seek(song.id, to: min(time($0.location.x, wide, length), max(0, length - 0.1))); held = nil })
        }
    }
    private func time(_ x: Double, _ width: Double, _ length: Double) -> Double { max(0, min(1, x / max(1, width))) * length }
}

struct SongRow: View {
    let model: Model
    let label: String
    let song: Song
    let typical: Double?
    let album: Double?
    let middle: Mix?
    /// Set while the detail is open: the name goes above its wave, with these columns beside it.
    let columns: [Column]?
    let waveWidth: Double
    let isCurrent: Bool
    let isSelected: Bool
    let isPlaying: Bool
    let edit: () -> Void
    let toggle: () -> Void

    enum Column: String {
        case gain = "GAIN", lufs = "LUFS", peak = "PEAK", bass = "BASS", sub = "SUB"
        var about: MixNote.About { switch self { case .gain, .lufs: .loudness; case .peak: .truePeak; case .bass: .band(.bass); case .sub: .band(.sub) } }
        var help: String {
            switch self {
            case .gain: "The change in dB that would match the song to the middle of the list"
            case .lufs: "Loudness of the whole song"
            case .peak: "Highest true peak, in dBTP"
            case .bass, .sub: "Against the middle of the list, in dB"
            }
        }
    }
    static let gap = 8.0, columnWidth = 50.0
    /// The middle of the list, as far as this row knows it.
    private var rest: Mix { var mix = middle ?? Mix(); mix.loudness = typical; return mix }
    /// The wave's width in a list this wide, the same in every row, leaving room for the name and the figures.
    static func wave(_ list: Double) -> Double {
        let room = list - 596
        return max(64, min(room, 480 + (room - 480) * 0.9))   // in a big window, long names get a little more too
    }
    static func columns(_ width: Double) -> [Column] {
        width >= 600 ? [.gain, .lufs, .peak, .bass, .sub] : width >= 480 ? [.gain, .lufs, .peak] : [.gain, .lufs]
    }

    private var size: WaveSize { Look.shared.waves }

    var body: some View {
        Group { if let columns { narrow(columns) } else { wide } }
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 12).frame(height: columns == nil ? size.pick(26, 46, 100) : size.pick(38, 58, 118))
            .background(isSelected ? Color.picked : .row, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isCurrent ? Color.accent : isSelected ? .faint : .line))
            .explain(song.name, "Drag it by its name to change the order. Double-click to play it, or right-click for more.")
            .contentShape(Rectangle())
    }

    private var playButton: some View {
        Button(action: toggle) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: size.pick(10, 12, 18)))
                .frame(width: 26, height: size.pick(20, 26, 40)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(isCurrent ? Color.accent : .dim)
        .explain("Play this song", "Plays or pauses it. The run goes on with the next song after it.", live: true)
        .accessibilityLabel(isPlaying ? "Pause \(song.name)" : "Play \(song.name)")
    }

    /// Beside the name in the low Narrow rows, and under it in the taller ones.
    private var tagUnder: Bool { song.skit && size != .narrow }
    /// Marks a song that is left out of the album average.
    @ViewBuilder private var skitTag: some View {
        if song.skit { SkitTag(size: size.pick(10, 11, 12)).layoutPriority(2) }
    }
    /// Skits are drawn fainter, as they don't count.
    private var strength: Double { song.skit ? 0.4 : 1 }

    private func wave(_ analysis: SongAnalysis) -> some View {
        RowWave(model: model, song: song, analysis: analysis, album: album, strength: strength, isCurrent: isCurrent)
            .explain { .wave }.accessibilityHidden(true)
    }

    private func narrow(_ columns: [Column]) -> some View {
        let mix = song.analysis?.mix
        let over = mix?.loudness.flatMap { a in typical.map { a - $0 } }, off = over.map { abs($0) > 1 } ?? false
        return HStack(spacing: Self.gap) {
            playButton
            Text(label).foregroundStyle(Color.faint).frame(width: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: size.pick(1, 4, 6)) {
                HStack(spacing: 8) {
                    Text(song.name).font(.system(size: size.pick(12, 13, 15), weight: .semibold)).lineLimit(1).help(song.url.lastPathComponent)
                    if !tagUnder { skitTag }
                    Spacer(minLength: 0)
                    if off, !song.skit, let over {
                        Text(over > 0 ? "LOUD" : "QUIET").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.bg).fixedSize()
                            .padding(.horizontal, 5).padding(.vertical, 1.5).background(matchColor(over), in: RoundedRectangle(cornerRadius: 3))
                            .explain { .reading(.loudness, song, rest, now: mix?.loudness.map(level)) }
                    }
                }
                if tagUnder { skitTag.padding(.top, -3) }
                if let analysis = song.analysis { wave(analysis).frame(height: tagUnder ? size.pick(12, 14, 60) : size.pick(12, 22, 78)) }
            }
            .frame(maxWidth: .infinity)
            if let mix {
                ForEach(columns, id: \.self) { column in
                    let (text, color) = value(column, mix, over)
                    Text(text).foregroundStyle(color == .even ? Color.dim : color).lineLimit(1)
                        .frame(width: Self.columnWidth, alignment: .trailing).opacity(strength)
                        .explain { column == .gain ? .gain(song, rest, text) : .reading(column.about, song, rest, now: text) }
                        .accessibilityLabel("\(column.rawValue) \(text)")
                }
            } else { ProgressView().controlSize(.small).accessibilityLabel("Measuring") }
        }
    }

    private func value(_ column: Column, _ mix: Mix, _ over: Double?) -> (String, Color) {
        func tone(_ band: Band) -> (String, Color) {
            bandDelta(mix, middle, band).map { (signed($0), toneColor($0)) } ?? ("–", .dim)
        }
        switch column {
        case .gain: return (gainText(over.map { -$0 }), over.map(matchColor) ?? .dim)
        case .lufs: return (mix.loudness.map(level) ?? "–", over.map(matchColor) ?? .dim)
        case .peak: return mix.truePeak.map { (String(format: "%+.1f", $0), $0 > 0 ? .veryHot : $0 > -1 ? .hot : .even) } ?? ("–", .dim)
        case .bass: return tone(.bass)
        case .sub: return tone(.sub)
        }
    }

    private var wide: some View {
        HStack(spacing: 8) {
            playButton
            Text(label).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Color.faint)
                .frame(width: 26, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.name).font(.system(size: size.pick(12, 14, 15), weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    .help(song.url.lastPathComponent)
                if tagUnder { skitTag }
            }
            .layoutPriority(1)
            if !tagUnder { skitTag }
            Button(action: edit) { Image(systemName: "pencil").frame(width: 24, height: size == .narrow ? 20 : 24) }
                .buttonStyle(.plain).foregroundStyle(Color.faint)
                .explain("Rename or edit info", "Changes the file name and the info saved in the file, such as artist, key and BPM.")
                .help("Rename or edit info").accessibilityLabel("Rename or edit info for \(song.name)")
            Spacer(minLength: 0)
            if let analysis = song.analysis {
                wave(analysis).frame(width: waveWidth, height: size.pick(16, 28, 84))
                tempoKey
                if let lufs = analysis.integrated {
                    if let typical { delta(lufs - typical).opacity(strength).explain { .diff(song, rest, signed(lufs - typical)) } }
                    Text(level(lufs)).frame(width: 42, alignment: .trailing).opacity(strength).explain { .reading(.loudness, song, rest, now: level(lufs)) }.help("Loudness of the whole song in LUFS")
                        .accessibilityLabel("\(level(lufs)) LUFS")
                } else {
                    if typical != nil { Color.clear.frame(width: 42, height: 1) }
                    Text("Silent").foregroundStyle(Color.dim).frame(width: 42, alignment: .trailing)
                }
                Text(clock(analysis.duration)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(Color.faint).frame(width: 36, alignment: .trailing)
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Measuring")
            }
        }
    }

    /// Tempo and key: what the file says, or else what the sound says.
    private var tempoKey: some View {
        HStack(spacing: 4) {
            fact(song.savedBPM.isEmpty ? song.fill[.bpm] : song.savedBPM, "Tempo").frame(width: 46, alignment: .trailing).explain { .bpm }
            fact(song.savedKey.isEmpty ? song.fill[.key] : song.savedKey, "Key").frame(width: 36, alignment: .leading).explain { .key }
        }
    }
    private func fact(_ value: String?, _ name: String) -> some View {
        Text(value ?? "").lineLimit(1).foregroundStyle(Color.ink).help(name).accessibilityLabel(value.map { "\(name) \($0)" } ?? "")
    }

    /// How far the song sits above or below the middle loudness of the list.
    private func delta(_ value: Double) -> some View {
        Text(String(format: "%+.1f", abs(value) < 0.05 ? 0 : value)).foregroundStyle(matchColor(value))
            .frame(width: 42, alignment: .trailing).help("Louder or quieter than the middle of the list, in LU")
            .accessibilityLabel(String(format: "%.1f LU %@ than the middle of the list", abs(value), value < 0 ? "quieter" : "louder"))
    }
}

struct MeterPanel: View {
    let model: Model
    private static let marks: [Double] = [0, -6, -12, -18, -24, -36, -48]
    private static func height(_ db: Double) -> Double { max(0, min(1, (db + 54) / 54)) }

    var body: some View {
        let song = model.songs.first { $0.id == model.currentID }?.analysis
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 8) {
                Canvas { context, size in
                    let top = 6.0, tall = size.height - 12
                    for mark in Self.marks {
                        let y = top + tall * (1 - Self.height(mark))
                        context.draw(Text("\(Int(mark))").font(.system(size: 10)).foregroundStyle(Color.dim),
                                     at: CGPoint(x: 22, y: y), anchor: .trailing)
                    }
                }
                .overlay { LevelBars(model: model, upright: true).padding(.vertical, 6).padding(.leading, 28) }
                .frame(width: 66)
                .explain { .output(model) }
                Text("L   R  dB").font(.system(size: 10)).foregroundStyle(Color.dim).padding(.leading, 22)
            }
            // Smaller boxes when a short window with large waves leaves little room.
            ViewThatFits(in: .vertical) {
                readings(song, small: false)
                readings(song, small: false, snug: true)
                readings(song, small: true)
                readings(song, small: true, paired: true)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .frame(width: 150, alignment: .leading)
        }
        .padding(16)
    }

    /// `snug` keeps the units in less height. `paired` puts the song's own figures two to a line, for the least room.
    private func readings(_ song: SongAnalysis?, small: Bool, snug: Bool = false, paired: Bool = false) -> some View {
        let gap = small ? 5.0 : snug ? 6 : 10, mix = song?.mix
        let pair = paired ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(alignment: .leading, spacing: gap))
        let width = mix?.width.map { $0 <= -40 ? "Mono" : level($0) } ?? (mix == nil ? "–" : "Mono")
        let bass = mix.flatMap { bandDelta($0, model.middle, .bass) }.map(signed) ?? "–"
        return VStack(alignment: .leading, spacing: gap) {
            reading("Loudness now", live: \.shortTerm, "LUFS, last 3 seconds", big: true, small: small, snug: snug).explain { .now(model) }
            reading("This instant", live: \.momentary, "LUFS, last 0.4 seconds", small: small, snug: snug)
                .explain { HelpCard("This instant", "The loudness of the last 0.4 seconds. It jumps with every hit, so use it to spot sudden jumps.", now: level(model.momentary), good: "No fixed range. Loudness Now is the steadier one to go by.") }
            pair {
                reading(paired ? "Song" : "Whole song", level(song?.integrated ?? silenceFloor), "LUFS", small: small, snug: snug, tight: paired)
                    .explain { .playing(model, .loudness, "Whole song", song.flatMap(\.integrated).map(level)) }
                reading(paired ? "Peak" : "Song peak", level(song?.peakDB ?? silenceFloor), "dBFS", small: small, snug: snug, tight: paired)
                    .explain { .playing(model, .truePeak, "Song peak", (song?.peakDB).map(level), what: "The highest sample in this song. Compare shows the true peak, which also counts what happens between samples and can be a little higher.") }
            }
            pair {
                reading("Width", width, "dB, whole song", small: small, snug: snug, tight: paired)
                    .explain { .playing(model, .width, "Stereo width", mix == nil ? nil : width) }
                reading("Bass", bass, "dB against the list", small: small, snug: snug, tight: paired)
                    .explain { .playing(model, .band(.bass), "Bass level", mix == nil ? nil : bass) }
            }
        }
    }

    private func reading(_ title: String, _ value: String = "", live: KeyPath<Model, Double>? = nil, _ unit: String, big: Bool = false, small: Bool, snug: Bool, tight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: small || snug ? 0 : 2) {
            Text(title.uppercased()).font(.label(10)).tracking(1.2).foregroundStyle(Color.faint)
            Group { if let live { LiveLevel(model: model, value: live) } else { Text(value) } }
                .font(.system(size: small ? (big ? 22 : 16) : snug ? (big ? 26 : 18) : big ? 34 : 20, weight: .semibold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
            if !small { Text(unit).font(.system(size: 11)).foregroundStyle(Color.faint) }
        }
        .padding(.horizontal, tight ? 8 : 12).padding(.vertical, small ? 4 : snug ? 5 : 8).frame(maxWidth: .infinity, alignment: .leading).help(unit)
        .background(Color.inset, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line))
        .accessibilityElement(children: .combine)
    }
}

/// The bar at the bottom: the app's name, the play controls in the middle, and the time.
struct Transport: View {
    let model: Model

    var body: some View {
        let current = model.songs.first { $0.id == model.currentID }
        HStack(spacing: 12) {
            ThemeLogo()
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 4) {
                HStack(spacing: 14) {
                    button("backward.end.fill", "Previous song") { model.step(-1) }
                    Button { model.player.toggle() } label: {
                        Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17))
                            .frame(width: 42, height: 42).background(model.isPlaying ? Color.playing : .accent, in: Circle())
                            .foregroundStyle(model.isPlaying ? Color.onPlaying : .onAccent)
                            .overlay { if model.isPlaying { Circle().strokeBorder(Color.onPlaying, lineWidth: Look.shared.theme == .standard ? 0 : 2) } }
                    }
                    .buttonStyle(.plain).keyboardShortcut(model.typing ? nil : KeyboardShortcut(.space, modifiers: []))
                    .disabled(model.songs.isEmpty)
                    .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
                    .explain("Play and pause", "Plays the run from the playhead. The Space bar does the same. This also works while help is on.", live: true)
                    button("forward.end.fill", "Next song") { model.step(1) }
                }
                HStack(spacing: 8) {
                    Text(current?.name ?? (model.songs.isEmpty ? "No songs yet" : "Press play to hear the run"))
                        .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if let current {
                        Text("\(clock(model.seconds)) / \(clock(current.analysis?.duration ?? 0))")
                            .monospacedDigit().foregroundStyle(Color.dim).fixedSize()
                    }
                }
                .font(.system(size: 12))
            }
            .frame(width: 240)
            HStack(spacing: 14) {
                if !model.songs.isEmpty {
                    VStack(alignment: .trailing, spacing: 2) {
                        let total = model.durations.reduce(0, +)
                        if let i = model.currentIndex {
                            Text("Project \(clock(model.durations[..<i].reduce(0, +) + model.seconds)) / \(clock(total))")
                                .font(.system(size: 13, weight: .medium))
                        } else {
                            Text("Project \(clock(total))").font(.system(size: 13, weight: .medium))
                        }
                        Text("\(model.songs.count) \(model.songs.count == 1 ? "song" : "songs")").font(.system(size: 12)).foregroundStyle(Color.dim)
                    }
                    .monospacedDigit().lineLimit(1)
                    .explain("Project time", "Where the playhead is in the whole run, and how long all the songs are together.")
                    Button("Hear Next Change") { model.hearCurrentChange() }.buttonStyle(LabButton()).fixedSize()
                        .disabled(!model.canHearChange)
                        .explain("Hear Next Change", "Plays the last 10 seconds of this song straight into the next one, so you can hear how they join.")
                        .help("Plays the last 10 seconds of this song straight into the next one")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 24).padding(.vertical, 10).background(Color.panel)
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 28, height: 28) }
            .buttonStyle(.plain).accessibilityLabel(label).explain(label, "Jumps to the start of the \(label.lowercased()) in the list. This also works while help is on.", live: true).help(label).disabled(model.currentID == nil)
    }
}
