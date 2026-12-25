import AppKit
import DataLabCore
import SwiftUI

/// What the help mode says about one thing on the screen.
struct HelpCard {
    enum State { case fine, little, far }
    var title: String
    var what: String
    /// What it reads right now, what it should read, and how to get it there.
    var now: String?
    var good: String?
    var state: State?
    var fix: String?
    /// The advice is about the whole song, so the live number keeps its plain color.
    var live = false

    init(_ title: String, _ what: String, now: String? = nil, good: String? = nil, state: State? = nil, fix: String? = nil) {
        self.title = title; self.what = what; self.now = now; self.good = good; self.state = state; self.fix = fix
    }
}

/// The help mode: the mouse turns into a question mark and whatever is under it explains itself.
/// Clicks do nothing while it is on, apart from the play controls and the ? button.
@Observable @MainActor final class Help {
    static let shared = Help()
    struct Shown { let id: ObjectIdentifier; let rect: CGRect; let mouse: CGPoint; let card: () -> HelpCard }
    private(set) var on = false
    private(set) var shown: Shown?
    @ObservationIgnored fileprivate var spots = NSHashTable<SpotView>.weakObjects()
    /// Fills the window; the cards are placed in its coordinates.
    @ObservationIgnored fileprivate weak var base: SpotView?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var passing = false

    func toggle() { on ? stop() : start() }
    func stop() {
        guard on else { return }
        on = false; shown = nil; passing = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NSCursor.arrow.set()
    }
    private func start() {
        on = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .cursorUpdate, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
                                                              .rightMouseDown, .rightMouseUp, .scrollWheel, .keyDown]) { event in
            MainActor.assumeIsolated { Help.shared.handle(event) ? nil : event }
        }
        // Once the spots are there, says how to leave, or explains what the mouse is already on.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
            guard on, let window = base?.window else { return }
            window.acceptsMouseMovedEvents = true
            if look(window.mouseLocationOutsideOfEventStream) == nil, let button = spots.allObjects.first(where: \.isButton) { show(button, at: nil) }
        }
    }

    /// True when the app must not see the event.
    private func handle(_ event: NSEvent) -> Bool {
        guard on, let base, let window = base.window, event.window === window, window.attachedSheet == nil else { return false }
        if event.type == .keyDown {
            guard event.keyCode == 53 else { return false }   // Escape
            stop()
            return true
        }
        let at = event.locationInWindow
        if event.type == .scrollWheel {
            DispatchQueue.main.async { [self] in if on { _ = look(at) } }
            return false
        }
        // The title bar and the edges still move and size the window.
        guard base.bounds.insetBy(dx: 4, dy: 4).contains(base.convert(at, from: nil)) else {
            if !passing { shown = nil }
            return false
        }
        let spot = look(at)
        switch event.type {
        case .leftMouseDown: passing = spot?.live == true; return !passing
        case .leftMouseDragged: return !passing
        case .leftMouseUp: defer { passing = false }; return !passing
        default: return true
        }
    }

    /// Finds the smallest thing under the mouse that can explain itself.
    private func look(_ at: CGPoint) -> SpotView? {
        Self.cursor.set()
        // Views under the mouse may set their own cursor after this.
        DispatchQueue.main.async { [self] in if on { Self.cursor.set() } }
        let found = spots.allObjects.filter { spot in
            guard spot.window != nil, !spot.isHiddenOrHasHiddenAncestor else { return false }
            let seen = spot.seen
            return !seen.isEmpty && seen.insetBy(dx: -2, dy: -5).contains(spot.convert(at, from: nil))
        }.min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        if let found { show(found, at: at) } else { shown = nil }
        return found
    }
    private func show(_ spot: SpotView, at: CGPoint?) {
        guard let base else { return }
        let rect = spot.convert(spot.seen, to: base)
        shown = Shown(id: ObjectIdentifier(spot), rect: rect, mouse: at.map { base.convert($0, from: nil) } ?? CGPoint(x: rect.midX, y: rect.midY), card: spot.card)
    }
    fileprivate func renew(_ spot: SpotView) {
        guard let old = shown, old.id == ObjectIdentifier(spot) else { return }
        shown = Shown(id: old.id, rect: old.rect, mouse: old.mouse, card: spot.card)
    }

    /// A question mark that shows on any background.
    private static let cursor: NSCursor = {
        let size = NSSize(width: 30, height: 34)
        let image = NSImage(size: size, flipped: false) { _ in
            let font = NSFont.systemFont(ofSize: 28, weight: .black)
            for (color, stroke) in [(NSColor.black, 16.0), (.white, 0)] {
                let text = NSAttributedString(string: "?", attributes: [.font: font, .foregroundColor: color, .strokeColor: color, .strokeWidth: -stroke])
                let box = text.size()
                text.draw(at: NSPoint(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2))
            }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 15, y: 17))
    }()
}

/// Marks where something is, so the help mode can find it wherever it has been scrolled to.
final class SpotView: NSView {
    var card: () -> HelpCard = { HelpCard("", "") }
    /// Still takes clicks while the help mode is on.
    var live = false
    var isButton = false
    /// The part that isn't scrolled away. `visibleRect` alone can reach past the view.
    var seen: CGRect { visibleRect.intersection(bounds) }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct Spot: NSViewRepresentable {
    enum Kind { case plain, live, button, base }
    let kind: Kind
    let card: () -> HelpCard
    func makeNSView(context: Context) -> SpotView {
        let view = SpotView()
        if kind == .base { Help.shared.base = view } else { Help.shared.spots.add(view) }
        updateNSView(view, context: context)
        return view
    }
    func updateNSView(_ view: SpotView, context: Context) {
        view.card = card; view.live = kind == .live || kind == .button; view.isButton = kind == .button
        // Not during the update itself, which may not change what is shown.
        DispatchQueue.main.async { Help.shared.renew(view) }
    }
}

private struct Explain: ViewModifier {
    let kind: Spot.Kind
    let card: () -> HelpCard
    func body(content: Content) -> some View {
        content.background { if Help.shared.on { Spot(kind: kind, card: card).accessibilityHidden(true) } }
    }
}

extension View {
    /// What the help mode says about this. `live` things still take clicks while it is on.
    func explain(live: Bool = false, _ card: @escaping () -> HelpCard) -> some View { modifier(Explain(kind: live ? .live : .plain, card: card)) }
    func explain(_ title: String, _ what: String, live: Bool = false) -> some View { explain(live: live) { HelpCard(title, what) } }
}

/// Turns the help mode on and off.
struct HelpButton: View {
    var body: some View {
        let on = Help.shared.on
        Button { Help.shared.toggle() } label: { Text("?").fontWeight(.heavy) }
            .buttonStyle(LabButton(primary: on))
            .help("Explains whatever you point at")
            .accessibilityLabel("Explain what I point at").accessibilityAddTraits(on ? .isSelected : [])
            .modifier(Explain(kind: .button) {
                HelpCard("Help is on", "Point at anything to see what it does. Readings also show the range to aim for and what to do when they are off. Clicks are paused, apart from the play controls.")
            })
    }
}

/// The card beside whatever the mouse is on. It never covers the bottom bar, so the play button stays in reach.
struct HelpLayer: View {
    @State private var size = CGSize(width: 310, height: 160)
    private static let bar = 90.0, wide = 310.0

    var body: some View {
        if Help.shared.on {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    Spot(kind: .base) { HelpCard("", "") }
                    if let shown = Help.shared.shown {
                        let at = Self.place(size, by: shown, in: geo.size)
                        CardView(card: shown.card()).frame(width: Self.wide)
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                            .offset(x: at.x, y: at.y)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// Under the thing if there is room, or else above it or beside it. Next to the mouse when the thing is large.
    private static func place(_ card: CGSize, by shown: Help.Shown, in window: CGSize) -> CGPoint {
        let large = shown.rect.height > 90 || shown.rect.width > 420
        let thing = large ? CGRect(origin: shown.mouse, size: .zero).insetBy(dx: -16, dy: -18) : shown.rect
        let room = CGRect(x: 10, y: 8, width: window.width - 20, height: window.height - bar - 8)
        let x = max(room.minX, min(room.maxX - card.width, thing.midX - card.width / 2))
        let y = max(room.minY, min(room.maxY - card.height, thing.midY - card.height / 2))
        let spots = [CGPoint(x: x, y: thing.maxY + 8), CGPoint(x: x, y: thing.minY - 8 - card.height),
                     CGPoint(x: thing.minX - 10 - card.width, y: y), CGPoint(x: thing.maxX + 10, y: y)]
        return spots.first { room.insetBy(dx: -1, dy: -1).contains(CGRect(origin: $0, size: card)) } ?? CGPoint(x: x, y: y)
    }
}

private struct CardView: View {
    let card: HelpCard
    var body: some View {
        let color: Color = card.state == .far ? .veryHot : card.state == .little ? .hot : card.state == .fine ? .even : .ink
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(card.title).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
                if let now = card.now { Text(now).font(.system(size: 14, weight: .semibold, design: .monospaced)).foregroundStyle(card.live ? Color.ink : color).fixedSize() }
            }
            Text(card.what).foregroundStyle(Color.dim)
            if let good = card.good { part("AIM FOR", good, .even) }
            if let fix = card.fix { part("WHAT TO DO", fix, color) } else if card.state == .fine { Text("This one is in range.").foregroundStyle(Color.even) }
            Divider().overlay(Color.line)
            Text("Press Esc or click ? to leave help").font(.system(size: 11)).foregroundStyle(Color.faint)
        }
        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).background(Color.panel2, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.faint))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }
    private func part(_ title: String, _ text: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.label(10, .semibold)).tracking(1.2).foregroundStyle(color)
            Text(text).foregroundStyle(Color.ink)
        }
    }
}

// MARK: What the readings say

extension HelpCard {
    /// What each reading means, whatever song it is about.
    static func about(_ about: MixNote.About) -> (title: String, what: String) {
        switch about {
        case .loudness: ("Loudness", "How loud the whole song is on average, in LUFS. Closer to 0 is louder.")
        case .truePeak, .clipping: ("Peak", "The highest point the sound reaches, in dBTP, counting what happens between samples. Above 0 it distorts.")
        case .punch: ("Punch", "How far the peaks stand above the loudest 3 seconds. A low number means the song is squashed by limiting.")
        case .range: ("Loudness range", "How far apart the quiet and loud parts are, in LU. A low number is steady, a high one has big swings.")
        case .band(let band): (band.name, "The level from \(Int(band.hz.lowerBound)) to \(Int(band.hz.upperBound)) Hz, against the middle of your list. Plus is hotter, minus is quieter.")
        case .width: ("Stereo width", "The sides against the center, in dB. Closer to 0 is wider, and a big minus is close to mono.")
        case .phase: ("Phase", "How alike left and right are, from 1 to -1.")
        case .lowEnd: ("Low end", "How alike left and right are below 120 Hz, from 1 to -1.")
        case .mono: ("Mono loss", "How much quieter the song gets in mono.")
        }
    }

    /// One reading of one song, with the range that fits the list and the fix when it is outside.
    static func reading(_ about: MixNote.About, _ song: Song, _ middle: Mix?, now: String?, title: String? = nil, what: String? = nil, good: String? = nil) -> HelpCard {
        let words = Self.about(about)
        var card = HelpCard(title ?? words.title, what ?? words.what, now: now)
        guard let mix = song.analysis?.mix else { card.fix = "Still measuring this song."; return card }
        if song.skit {
            card.good = "Nothing. This song is marked [skit], so it isn't held against the others."
            return card
        }
        guard let goal = goal(about, mix, against: middle) else {
            card.good = middle?.loudness == nil ? "Add another song, and this will show the range that fits your list." : nil
            return card
        }
        card.good = good ?? goal.good
        card.state = goal.note == nil ? .fine : goal.note!.serious ? .far : .little
        card.fix = goal.fix
        return card
    }

    static func heading(_ about: MixNote.About, _ middle: Mix?) -> HelpCard {
        let words = Self.about(about)
        return HelpCard(words.title, words.what, good: goal(about, middle ?? Mix(), against: middle)?.good)
    }

    @MainActor static func album(_ model: Model) -> HelpCard {
        let off = model.typicalLUFS.map { middle in
            model.songs.indices.filter { i in !model.songs[i].skit && model.songs[i].analysis?.integrated.map { abs($0 - middle) > 1 } == true }
        } ?? []
        var card = HelpCard("Album average", "How loud the songs are together, played as one album. Songs marked [skit] are left out.",
                            now: model.albumLUFS.map { level($0) + " LUFS" },
                            good: "There is no single right number. Spotify plays music at about -14 LUFS by default, so a louder album is turned down there. What counts more is that the songs match.")
        if off.isEmpty { return card }
        card.state = .little
        card.fix = "\(off.count == 1 ? "Song" : "Songs") \(off.map(model.label).joined(separator: ", ")) \(off.count == 1 ? "is" : "are") more than 1 LU away from the middle of the list. Point at a song's LUFS to see how far to move it, or right-click a skit to leave it out."
        return card
    }

    static let wave = HelpCard("Heat wave", "The song from start to end. Taller is louder. Blue is quieter than the album average, green matches it, and yellow, orange and red are louder. Click or drag in it to move the playhead.",
                               good: "Mostly green, with some yellow or orange in the big parts. A quiet intro in blue is normal.")

    static let bpm = HelpCard("BPM", "The tempo. It comes from the file's info, or is worked out from the sound when the file has none.",
                              good: "No fixed range. Songs with close tempos run into each other more smoothly.")
    static let key = HelpCard("Key", "The musical key. It comes from the file's info, or is worked out from the sound when the file has none.",
                              good: "No fixed range. Songs in the same or a related key run into each other more smoothly.")
    static let diffHead = HelpCard("Difference", "How much louder or quieter the song is than the middle of your list, in LU.", good: "-1.0 to +1.0 LU.")
    static let gainHead = HelpCard("Gain", "How far to turn the song up or down to match the middle of your list, in dB.", good: "1.0 dB or less, up or down.")
    static func diff(_ song: Song, _ middle: Mix?, _ now: String) -> HelpCard {
        reading(.loudness, song, middle, now: now, title: diffHead.title, what: diffHead.what, good: diffHead.good)
    }
    static func gain(_ song: Song, _ middle: Mix?, _ now: String) -> HelpCard {
        reading(.loudness, song, middle, now: now, title: gainHead.title, what: gainHead.what, good: gainHead.good)
    }

    /// A reading of the song that is playing.
    @MainActor static func playing(_ model: Model, _ about: MixNote.About, _ title: String, _ now: String?, what: String? = nil) -> HelpCard {
        guard let song = model.songs.first(where: { $0.id == model.currentID }) else {
            return HelpCard(title, what ?? Self.about(about).what, good: "Play a song to see its reading and the range for it.")
        }
        return reading(about, song, model.middle, now: now, title: title, what: what)
    }
    @MainActor static func output(_ model: Model) -> HelpCard {
        var card = playing(model, .truePeak, "Output level", level(model.loudest) + " dB",
                what: "The level going out right now, left and right. Green is safe, amber is close to the top and red is at the limit.")
        card.live = true
        return card
    }
    @MainActor static func now(_ model: Model) -> HelpCard {
        var card = HelpCard("Loudness now", "The loudness of the last 3 seconds. Watch it across a change between songs: a big jump is what a listener notices.",
                            now: level(model.shortTerm) + " LUFS")
        if let mix = model.songs.first(where: { $0.id == model.currentID })?.analysis?.mix, let peak = mix.truePeak, let punch = mix.punch, let whole = mix.loudness {
            card.good = "Around \(level(whole)) LUFS, this song's average, and up to \(level(peak - punch)) in its loudest part."
        } else { card.good = "Play a song to see the range for it." }
        return card
    }
}
