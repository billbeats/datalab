import DataLabCore
import SwiftUI

/// The divider between the songs and the right side. Click it to open or close the song detail, drag it to size the detail.
struct DetailHandle: View {
    @Bindable var model: Model
    let total: Double
    @State private var from: Double?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.line).frame(width: 1)
            Image(systemName: model.detail ? "chevron.right" : "chevron.left").font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.dim).frame(width: 16, height: 44)
                .background(Color.panel2, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.line))
        }
        .frame(width: 18).frame(maxHeight: .infinity).contentShape(Rectangle()).pointerStyle(.columnResize)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { drag in
                guard abs(drag.translation.width) > 3 || from != nil else { return }
                if from == nil { from = model.detail ? DetailPanel.fit(model.detailWidth, total) : DetailPanel.narrowest }
                if !model.detail, drag.translation.width < -20 { model.detail = true }
                model.detailWidth = DetailPanel.fit(from! - drag.translation.width, total)
            }
            .onEnded { _ in
                if from == nil { model.detail.toggle() }
                from = nil
            })
        .explain("Song detail", model.detail ? "Click to close the detail, or drag to make it wider or narrower." : "Click to open the detail of the picked song: its numbers, trim, tonal map and stereo width.")
        .help(model.detail ? "Drag to resize, click to close the song detail" : "Click to open the song detail")
        .accessibilityElement().accessibilityLabel(model.detail ? "Close song detail" : "Open song detail")
        .accessibilityAddTraits(.isButton).accessibilityAction { model.detail.toggle() }
    }
}

/// Everything about one song: its key numbers, heat wave with trim, tonal map and stereo width.
struct DetailPanel: View {
    let model: Model
    static let narrowest = 420.0
    static func fit(_ width: Double, _ total: Double) -> Double { max(narrowest, min(width, total - 400)) }

    var body: some View {
        VStack(spacing: 0) {
            MeterStrip(model: model).padding(.horizontal, 20).padding(.vertical, 10)
            Divider().overlay(Color.line)
            if let song = model.shownSong { content(song) } else { Spacer() }
        }
    }

    @ViewBuilder private func content(_ song: Song) -> some View {
        let middle = model.middle, playing = model.isPlaying && model.currentID == song.id
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Text(song.name).font(.head(24, .bold)).lineLimit(1).truncationMode(.middle).help(song.name)
                    Spacer(minLength: 0)
                    Button { if model.currentID == song.id { model.player.toggle() } else { model.player.play(song.id) } } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 14, height: 16)
                    }
                    .buttonStyle(LabButton()).explain("Play this song", "Plays or pauses the song shown here.", live: true).accessibilityLabel(playing ? "Pause this song" : "Play this song")
                }
                if let analysis = song.analysis {
                    let mix = analysis.mix
                    numbers(song, mix, middle)
                    TrimWave(model: model, song: song, analysis: analysis).id(song.id)
                    head("TONAL MAP", "This song's tone against the rest of the list")
                    ToneMap(song: song, mix: mix, range: middle == nil ? [] : model.toneRange, middle: middle)
                    head("STEREO WIDTH", "How far each tone range spreads from the center")
                    WidthMap(song: song, mix: mix, middle: middle)
                } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(40) }
            }
            .padding(20)
        }
    }

    private func head(_ title: String, _ note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.label(11, .semibold)).tracking(1.2).foregroundStyle(Color.dim).fixedSize()
            Text(note).font(.system(size: 11)).foregroundStyle(Color.faint).lineLimit(1)
        }
        .padding(.top, 4)
    }

    private func numbers(_ song: Song, _ mix: Mix, _ middle: Mix?) -> some View {
        let gain = mix.loudness.flatMap { a in middle?.loudness.map { $0 - a } }
        return HStack(alignment: .top, spacing: 0) {
            number("GAIN", gainText(gain), "dB", gain.map { matchColor(-$0) }, "The change that would match this song to the middle of the list") { .gain(song, middle, gainText(gain)) }
            number("LOUDNESS", mix.loudness.map(level) ?? "–", "LUFS", gain.map { matchColor(-$0) }, "Loudness of the whole song") { .reading(.loudness, song, middle, now: mix.loudness.map(level)) }
            number("PEAK", mix.truePeak.map { String(format: "%+.1f", $0) } ?? "–", "dBTP", mix.truePeak.map { $0 > 0 ? .veryHot : $0 > -1 ? .hot : .ink }, "Highest true peak") { .reading(.truePeak, song, middle, now: mix.truePeak.map { String(format: "%+.1f", $0) }) }
            ForEach([Band.bass, .sub], id: \.self) { band in
                let delta = bandDelta(mix, middle, band)
                number(band.name.uppercased(), delta.map(signed) ?? "–", "dB", delta.map(toneColor), "\(band.name) against the middle of the list") { .reading(.band(band), song, middle, now: delta.map(signed)) }
            }
        }
    }
    private func number(_ title: String, _ value: String, _ unit: String, _ color: Color?, _ help: String, _ card: @escaping () -> HelpCard) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.label(10)).tracking(1.2).foregroundStyle(Color.faint)
            Text(value).font(.system(size: 20, weight: .semibold, design: .monospaced)).foregroundStyle(color == .even ? Color.ink : color ?? .ink)
            Text(unit).font(.system(size: 11)).foregroundStyle(Color.faint)
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).explain(card).help(help).accessibilityElement(children: .combine)
    }
}

func gainText(_ gain: Double?) -> String {
    guard let gain else { return "–" }
    return abs(gain) < 0.05 ? "0.0" : (gain > 0 ? "↑" : "↓") + String(format: "%.1f", abs(gain))
}
/// One decimal with its sign, and never "-0.0".
func signed(_ value: Double) -> String { abs(value) < 0.05 ? "0.0" : String(format: "%+.1f", value) }
func bandDelta(_ mix: Mix, _ middle: Mix?, _ band: Band) -> Double? {
    guard let a = mix.bands[band.rawValue], let b = middle?.bands[band.rawValue] else { return nil }
    return a - b
}
/// The same limits as Compare: 2 dB, then 3.5.
func toneColor(_ delta: Double) -> Color { abs(delta) <= 2 ? .even : delta < 0 ? .quiet : delta <= 3.5 ? .hot : .veryHot }

/// The output meter on one line, for when the song detail takes the meter's place.
private struct MeterStrip: View {
    let model: Model
    var body: some View {
        HStack(spacing: 14) {
            LevelBars(model: model, upright: false).frame(height: 16).explain { .output(model) }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("NOW").font(.label(10)).tracking(1.2).foregroundStyle(Color.faint)
                LiveLevel(model: model, value: \.shortTerm, alignment: .trailing).font(.system(size: 17, weight: .semibold, design: .monospaced)).frame(width: 56)
                Text("LUFS").font(.system(size: 11)).foregroundStyle(Color.faint)
            }
            .explain { .now(model) }.help("Loudness of the last 3 seconds").accessibilityElement(children: .combine)
        }
    }
}

/// The song's heat wave. Click it to jump there. The trim handles leave an intro or outro out of the readings.
private struct TrimWave: View {
    let model: Model
    let song: Song
    let analysis: SongAnalysis
    private var trimming: Bool {
        get { model.trimming == song.id }
        nonmutating set { model.trimming = newValue ? song.id : nil }
    }
    @State private var draft: ClosedRange<Double>?
    @State private var held: Double?

    private static let shortest = 5.0
    private var tall: Double { Look.shared.waves.pick(70, 110, 180) }
    private var length: Double { analysis.duration }
    private var part: ClosedRange<Double> { draft ?? song.trim ?? 0...length }
    private var handles: Bool { (trimming || song.trim != nil) && length > Self.shortest }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let wide = geo.size.width
                ZStack(alignment: .topLeading) {
                    HeatWave(analysis: analysis, trim: draft ?? song.trim, album: model.albumLUFS)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { held = time($0.location.x, wide) }
                            .onEnded { model.seek(song.id, to: min(time($0.location.x, wide), length - 0.1)); held = nil })
                    if held != nil || model.currentID == song.id { WavePlayhead(model: model, held: held, length: length) }
                    if handles {
                        handle("Start of the reading", part.lowerBound, wide) { max(0, min($0, part.upperBound - Self.shortest))...part.upperBound }
                        handle("End of the reading", part.upperBound, wide) { part.lowerBound...min(length, max($0, part.lowerBound + Self.shortest)) }
                    }
                }
                .coordinateSpace(.named("wave"))
            }
            .frame(height: tall).background(Color.inset, in: RoundedRectangle(cornerRadius: 6))
            .explain { .wave }
            HStack {
                Text(clock(0)); Spacer(); Text(clock(length / 2)); Spacer(); Text(clock(length))
            }
            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.faint).accessibilityHidden(true)
            HStack(spacing: 8) {
                Text("Against the album: quieter").fixedSize()
                LinearGradient(colors: (0...10).map { Color.heat(-6 + Double($0)) }, startPoint: .leading, endPoint: .trailing)
                    .frame(width: 60, height: 8).clipShape(RoundedRectangle(cornerRadius: 3)).accessibilityHidden(true)
                Text("louder")
                Spacer(minLength: 0)
                if song.trim != nil { Button("Clear Trim") { trimming = false; model.setTrim(song.id, nil) }.fixedSize().explain("Clear Trim", "Counts the whole song in the readings again.") }
                Button("Trim") { trimming.toggle() }.fixedSize()
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(handles ? Color.accent : .clear))
                    .explain("Trim", "Shows handles to leave an intro or outro out of every reading, the album average included. The file, playback and exports stay whole.").help("Shows handles that leave an intro or outro out of the readings").accessibilityAddTraits(handles ? .isSelected : [])
            }
            .buttonStyle(LabButton()).font(.system(size: 11)).foregroundStyle(Color.faint)
            if handles {
                Text(draft == nil && song.trim == nil ? "Drag the handles in from the ends. What is outside them is left out of the readings."
                     : "Reading \(clock(part.lowerBound)) to \(clock(part.upperBound)). The file and playback stay whole.")
                    .font(.system(size: 12)).foregroundStyle(Color.dim)
            }
        }
    }

    private func time(_ x: Double, _ width: Double) -> Double { max(0, min(1, x / max(1, width))) * length }

    private func handle(_ name: String, _ at: Double, _ width: Double, _ moved: @escaping (Double) -> ClosedRange<Double>) -> some View {
        ZStack(alignment: .top) {
            Rectangle().fill(Color.ink).frame(width: 2)
            RoundedRectangle(cornerRadius: 2).fill(Color.ink).frame(width: 12, height: 12)
        }
        .frame(width: 20, height: tall).contentShape(Rectangle()).pointerStyle(.columnResize)
        .offset(x: at / length * width - 10)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wave"))
            .onChanged { draft = moved(time($0.location.x, width)) }
            .onEnded { _ in save() })
        .accessibilityElement().accessibilityLabel(name).accessibilityValue(clock(at))
        .accessibilityAdjustableAction { way in
            draft = moved(at + (way == .increment ? 1 : -1))
            save()
        }
    }
    private func save() {
        guard let picked = draft else { return }
        // Back at both ends is the same as no trim.
        model.setTrim(song.id, picked.lowerBound < 0.25 && picked.upperBound > length - 0.25 ? nil : picked)
        trimming = true
        draft = nil
    }
}

/// Apart from the wave, so the wave is not drawn again as it moves.
struct WavePlayhead: View {
    let model: Model
    let held: Double?
    let length: Double
    var body: some View { Layer(model: model, held: held, length: length, color: NSColor(Color.accent)).allowsHitTesting(false) }

    /// A plain layer that the model moves directly, as with `LevelBars`.
    private struct Layer: NSViewRepresentable {
        let model: Model
        let held: Double?
        let length: Double
        let color: NSColor
        func makeNSView(context: Context) -> Line { let line = Line(); model.lines.add(line); return line }
        func updateNSView(_ line: Line, context: Context) {
            line.layer?.sublayers?.first?.backgroundColor = color.cgColor
            line.length = length; line.held = held; line.show(model.position)
        }
    }

    final class Line: NSView {
        var length = 0.0, held: Double?
        private var seconds = 0.0
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.addSublayer(CALayer()) }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); show(seconds) }
        func show(_ now: Double) {
            seconds = now
            let x = (min(1, (held ?? now) / max(0.1, length)) * (bounds.width - 2) * 2).rounded() / 2, frame = CGRect(x: x, y: 0, width: 2, height: bounds.height)
            guard let line = layer?.sublayers?.first, line.frame != frame else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true); line.frame = frame; CATransaction.commit()
        }
    }
}

private func hertz(_ hz: Double) -> String {
    hz < 995 ? "\(Int((hz / 5).rounded()) * 5) Hz" : String(format: hz < 9950 ? "%.1f kHz" : "%.0f kHz", hz / 1000)
}

private func hertz(_ range: ClosedRange<Double>) -> String {
    let low = hertz(range.lowerBound), high = hertz(range.upperBound), unit = high.suffix(3)
    return (low.hasSuffix(unit) ? String(low.dropLast(unit == "kHz" ? 4 : 3)) : low) + " to " + high
}

/// The song's tone curve over the range the list sits in: orange where it is too hot, blue where it is too quiet.
private struct ToneMap: View {
    let song: Song
    let mix: Mix
    let range: [ClosedRange<Double>?]
    let middle: Mix?
    @State private var over: Double?

    private static let left = 34.0, foot = 18.0
    private func x(_ hz: Double, _ size: CGSize) -> Double { Self.left + log2(hz / 20) / log2(1000) * (size.width - Self.left) }
    /// A value between two points of a curve.
    private func value(_ curve: [Double?], at hz: Double) -> Double? {
        let i = max(0, min(Double(curve.count - 1), 6 * log2(hz / 20))), low = Int(i)
        guard curve.indices.contains(low), let a = curve[low] else { return nil }
        guard low + 1 < curve.count, let b = curve[low + 1] else { return a }
        return a + (b - a) * (i - Double(low))
    }

    var body: some View {
        let _ = Look.shared.theme
        let tone = smooth(mix.tone), rest = middle.map { smooth($0.tone) } ?? []
        let low = range.map { $0?.lowerBound }, high = range.map { $0?.upperBound }
        let spans = range.isEmpty ? [] : toneSpans(mix.tone, outside: range)
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                Canvas { context, size in draw(context, size, tone, rest, low, high) }
                    .onContinuousHover { if case .active(let p) = $0, p.x > Self.left { over = p.x } else { over = nil } }
                    .overlay(alignment: .topLeading) {
                        if let over {
                            let hz = 20 * exp2((over - Self.left) / max(1, geo.size.width - Self.left) * log2(1000))
                            Rectangle().fill(Color.dim).frame(width: 1, height: geo.size.height - Self.foot).offset(x: over).allowsHitTesting(false)
                            if let v = value(tone, at: hz) {
                                let gap = value(rest, at: hz).map { String(format: ", %.1f dB %@ the middle", abs(v - $0), v < $0 ? "under" : "over") } ?? ""
                                Text(hertz(hz) + gap).font(.system(size: 11, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(Color.panel2, in: RoundedRectangle(cornerRadius: 4)).fixedSize()
                                    .frame(maxWidth: .infinity, alignment: .trailing).padding(4).allowsHitTesting(false)
                            }
                        }
                    }
            }
            .frame(height: 210)
            .explain { card(spans) }
            .accessibilityElement().accessibilityLabel("Tonal map")
            if range.isEmpty {
                Text("Add another song to see what is too hot or too quiet.").foregroundStyle(Color.dim)
            } else {
                chips
                VStack(alignment: .leading, spacing: 4) {
                    if spans.isEmpty { Text("Nothing is too hot or too quiet against the rest.").foregroundStyle(Color.dim) }
                    line("Too hot", spans.filter { $0.over > 0 }, .hot)
                    line("Too quiet", spans.filter { $0.over < 0 }, .quiet)
                }
            }
        }
        .font(.system(size: 13))
    }

    @ViewBuilder private func line(_ title: String, _ spans: [ToneSpan], _ color: Color) -> some View {
        if !spans.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).fontWeight(.semibold).foregroundStyle(color).frame(width: 66, alignment: .leading)
                Text(spans.prefix(3).map { "\(hertz($0.hz)) by \(String(format: "%.1f", abs($0.over))) dB" }.joined(separator: ", "))
                    .foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func card(_ spans: [ToneSpan]) -> HelpCard {
        var card = HelpCard("Tonal map", "The song's tone from low on the left to high on the right. The gray area is where most of your songs sit. Orange is too hot, blue is too quiet.")
        if range.isEmpty { card.good = "Add another song, and this will show the range that fits your list."; return card }
        card.good = "The line inside the gray area."
        guard !song.skit else { return card }
        card.state = spans.isEmpty ? .fine : abs(spans[0].over) > 3.5 ? .far : .little
        guard let worst = spans.first else { return card }
        let center = (worst.hz.lowerBound * worst.hz.upperBound).squareRoot(), hot = worst.over > 0
        card.fix = "Start at \(hertz(worst.hz)), which is \(String(format: "%.1f", abs(worst.over))) dB too \(hot ? "hot" : "quiet")."
        if let band = Band.allCases.first(where: { $0.hz.contains(center) }) { card.fix! += " " + hint(band, hot: hot) }
        return card
    }

    private var chips: some View {
        HStack(spacing: 5) {
            ForEach(Band.allCases, id: \.self) { band in
                let delta = bandDelta(mix, middle, band), color = delta.map(toneColor) ?? .faint
                VStack(spacing: 1) {
                    Text(band.name.uppercased()).font(.system(size: 9, weight: .medium)).foregroundStyle(Color.dim)
                    Text(delta.map(signed) ?? "–").font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(color == .even ? Color.ink : color)
                }
                .lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 5)
                .background(color == .even ? Color.inset : color.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color == .even ? Color.line : color))
                .explain { .reading(.band(band), song, middle, now: delta.map(signed)) }
                .help("\(Int(band.hz.lowerBound)) to \(Int(band.hz.upperBound)) Hz against the middle of the list, in dB")
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ tone: [Double?], _ rest: [Double?], _ low: [Double?], _ high: [Double?]) {
        let top = (((tone + high).compactMap { $0 }.max() ?? 0) / 6).rounded(.up) * 6, bottom = top - 42
        let tall = size.height - Self.foot
        func y(_ db: Double) -> Double { max(0, min(tall, (top - db) / 42 * tall)) }
        for db in stride(from: top, through: bottom, by: -6) {
            context.fill(Path(CGRect(x: Self.left, y: y(db), width: size.width - Self.left, height: 1)), with: .color(.line.opacity(0.6)))
            if db > bottom {
                context.draw(Text(db == 0 ? "0" : String(format: "%+.0f", db)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.faint),
                             at: CGPoint(x: Self.left - 6, y: max(6, y(db))), anchor: .trailing)
            }
        }
        for (hz, name) in [(20.0, "20"), (100, "100"), (250, "250"), (1000, "1k"), (4000, "4k"), (20000, "20k")] {
            let at = x(hz, size)
            context.fill(Path(CGRect(x: min(at, size.width - 1), y: 0, width: 1, height: tall)), with: .color(.line.opacity(0.6)))
            context.draw(Text(name).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.faint),
                         at: CGPoint(x: at, y: size.height), anchor: hz == 20 ? .bottomLeading : hz == 20000 ? .bottomTrailing : .bottom)
        }
        // Two points of width at a time: the list's range, then what is outside it, then the curves.
        var band = Path(), hot = Path(), cold = Path(), center = Path(), before: CGPoint?, lines = [Path(), Path(), Path()], last: CGPoint?
        for at in stride(from: Self.left, through: size.width, by: 2) {
            let hz = 20 * exp2((at - Self.left) / (size.width - Self.left) * log2(1000))
            let l = value(low, at: hz), h = value(high, at: hz)
            if let l, let h { band.addRect(CGRect(x: at, y: y(h), width: 2, height: y(l) - y(h))) }
            if let m = value(rest, at: hz) {
                let point = CGPoint(x: at, y: y(m))
                if before == nil { center.move(to: point) } else { center.addLine(to: point) }
                before = point
            }
            guard let v = value(tone, at: hz) else { last = nil; continue }
            var side = 0
            if let h, v > h { side = 1; hot.addRect(CGRect(x: at, y: y(v), width: 2, height: y(h) - y(v))) }
            if let l, v < l { side = 2; cold.addRect(CGRect(x: at, y: y(l), width: 2, height: y(v) - y(l))) }
            let point = CGPoint(x: at, y: y(v))
            if let last { lines[side].move(to: last); lines[side].addLine(to: point) }
            last = point
        }
        context.fill(band, with: .color(.faint.opacity(0.28)))
        context.stroke(center, with: .color(.dim), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        context.fill(hot, with: .color(.hot.opacity(0.4)))
        context.fill(cold, with: .color(.quiet.opacity(0.4)))
        for (path, color) in zip(lines, [Color.ink, .hot, .quiet]) {
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

/// How wide each tone range is, spreading left and right from the center, with the middle of the list marked.
private struct WidthMap: View {
    let song: Song
    let mix: Mix
    let middle: Mix?
    /// 0 for mono, 1 when the sides are as strong as the middle.
    private static func spread(_ db: Double) -> Double { min(1, atan(pow(10, db / 20)) / (.pi / 4)) }

    var body: some View {
        let _ = Look.shared.theme
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 5) {
                ForEach(Band.allCases.reversed(), id: \.self) { band in
                    let width = mix.widths[band.rawValue], rest = middle?.widths[band.rawValue]
                    HStack(spacing: 10) {
                        Text(band.name).font(.system(size: 11)).foregroundStyle(Color.dim).frame(width: 54, alignment: .leading)
                        Canvas { context, size in
                            let mid = size.width / 2
                            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(.inset))
                            if let width {
                                let w = max(2, Self.spread(width) * mid)
                                context.fill(Path(roundedRect: CGRect(x: mid - w, y: 2, width: w * 2, height: size.height - 4), cornerRadius: 3),
                                             with: .linearGradient(Gradient(colors: [.quiet, .even, .quiet]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
                            }
                            if let rest {
                                let w = Self.spread(rest) * mid
                                for at in [mid - w, mid + w] { context.fill(Path(CGRect(x: at - 1, y: 0, width: 2, height: size.height)), with: .color(.ink)) }
                            }
                            context.fill(Path(CGRect(x: mid, y: 0, width: 1, height: size.height)), with: .color(.dim))
                        }
                        .frame(height: 18)
                        Text(width.map { $0 <= -40 ? "Mono" : String(format: "%.1f dB", $0) } ?? "–")
                            .font(.system(size: 11, weight: .medium, design: .monospaced)).frame(width: 62, alignment: .trailing)
                    }
                    .explain {
                        var card = HelpCard("\(band.name) width", "How far this range spreads from the center. The upright marks show the middle of your list.",
                                            now: width.map { $0 <= -40 ? "Mono" : String(format: "%.1f dB", $0) },
                                            good: rest.map { $0 <= -40 ? "Close to mono, like the middle of your list." : String(format: "About %.1f dB, like the middle of your list.", $0) })
                        if band == .sub || band == .bass, let low = goal(.lowEnd, mix, against: middle) {
                            card.good = [card.good, "Keep the low end near the center, above all for vinyl."].compactMap { $0 }.joined(separator: " ")
                            if let note = low.note { card.state = note.serious ? .far : .little; card.fix = low.fix }
                        }
                        return card
                    }
                    .help("Sides against the center in the \(band.name.lowercased()) range. Higher is wider.")
                    .accessibilityElement(children: .combine)
                }
                HStack(spacing: 10) {
                    Color.clear.frame(width: 54, height: 1)
                    HStack { Text("Left"); Spacer(); Text("Center"); Spacer(); Text("Right") }
                    Color.clear.frame(width: 62, height: 1)
                }
                .font(.system(size: 10)).foregroundStyle(Color.faint).accessibilityHidden(true)
            }
            Text(summary).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
                .explain { .reading(.width, song, middle, now: mix.width.map { String(format: "%.1f dB", $0) }) }
        }
        .font(.system(size: 13))
    }

    private var summary: String {
        guard let width = mix.width else { return "This song is mono." }
        if width <= -40 { return "This song is as good as mono." + (middle == nil ? "" : " The upright marks show the middle of the list.") }
        var text = String(format: "Whole song: %.1f dB", width)
        if let rest = middle?.width {
            let gap = width - rest
            text += abs(gap) < 0.5 ? ", about as wide as the rest." : String(format: ", %.1f dB %@ than the rest.", abs(gap), gap > 0 ? "wider" : "narrower")
        } else { text += "." }
        return text + (middle == nil ? "" : " The upright marks show the middle of the list.")
    }
}

/// The album cover, large, over everything but the play controls.
struct CoverView: View {
    let model: Model
    var body: some View {
        if model.showingCover, let image = model.largeCover {
            ZStack {
                Color.bg.opacity(0.96)
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 10)).padding(24)
                    .contextMenu { ChangeCover(model: model) }
                Button("Close") { model.showingCover = false }.keyboardShortcut(.cancelAction).buttonStyle(LabButton())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(20)
            }
            .contentShape(Rectangle()).onTapGesture { model.showingCover = false }
            .accessibilityElement(children: .contain).accessibilityLabel("Album cover")
        }
    }
}

struct ChangeCover: View {
    let model: Model
    var body: some View {
        Button(model.cover == nil ? "Add Album Cover…" : "Change Album Cover…") { if let url = chooseCover() { model.setCover(url) } }
    }
}
