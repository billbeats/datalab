import AppKit
import CoreText
import SwiftUI
import WebKit

/// StemLab's themes, in its order and with its colors.
enum Theme: String, CaseIterable {
    case standard = "", noirGrime = "ng", goldbrick = "gb", superBeatBoy = "sb", nightDrive = "nd", tapeRoom = "tr"
    case terminal = "tm", crateDigger = "cd", daylight = "dl", highContrast = "hc"

    struct Palette {
        let bg, panel, panel2, inset, row, line, ink, dim, faint, accent, onAccent: Color
        init(_ bg: UInt32, _ panel: UInt32, _ panel2: UInt32, _ inset: UInt32, _ row: UInt32, _ line: UInt32,
             _ ink: UInt32, _ dim: UInt32, _ faint: UInt32, _ accent: UInt32, _ onAccent: UInt32) {
            self.bg = Color(hex: bg); self.panel = Color(hex: panel); self.panel2 = Color(hex: panel2)
            self.inset = Color(hex: inset); self.row = Color(hex: row); self.line = Color(hex: line)
            self.ink = Color(hex: ink); self.dim = Color(hex: dim); self.faint = Color(hex: faint)
            self.accent = Color(hex: accent); self.onAccent = Color(hex: onAccent)
        }
    }
    private static let palettes: [Theme: Palette] = [
        .standard: Palette(0x0b0b0c, 0x121213, 0x1c1c1e, 0x060607, 0x161618, 0x26262a, 0xf1ede4, 0xb8b2a6, 0x8c877d, 0xe8483b, 0xffffff),
        .noirGrime: Palette(0x000000, 0x0a0a0a, 0x171717, 0x000000, 0x0d0d0d, 0x303030, 0xffffff, 0xc4c4c4, 0x8a8a8a, 0xffffff, 0x000000),
        .goldbrick: Palette(0x000000, 0x0b0a06, 0x1a1709, 0x000000, 0x0e0d07, 0x3a3418, 0xfff6d6, 0xd9cc95, 0x9a8d5a, 0xf6d75e, 0x000000),
        .superBeatBoy: Palette(0x9bbc0f, 0x8bac0f, 0x7f9f0f, 0x94b50f, 0x96b70f, 0x306230, 0x0f380f, 0x306230, 0x4f7a2a, 0x0f380f, 0x9bbc0f),
        .nightDrive: Palette(0x07040a, 0x100814, 0x1c0e20, 0x050307, 0x0c0610, 0x3a1636, 0xffe9f4, 0xd9a6c8, 0x9a6f8c, 0xff2d8a, 0xffffff),
        .tapeRoom: Palette(0x1d1610, 0x2a2017, 0x352819, 0x160f0a, 0x221911, 0x4a3826, 0xf3e6cc, 0xc9b48f, 0x8f7a5c, 0xe9a43b, 0x1d1610),
        .terminal: Palette(0x020a04, 0x06140a, 0x0a1f10, 0x010602, 0x041008, 0x0f3a1c, 0x7dff9a, 0x47c46a, 0x2f8a4a, 0x39ff6a, 0x021004),
        .crateDigger: Palette(0x141210, 0x1f1b17, 0x2a241e, 0x0e0c0a, 0x191512, 0x3a322a, 0xf1e8da, 0xc2b39c, 0x8a7d6a, 0xc8412f, 0xffffff),
        .daylight: Palette(0xf7f5f0, 0xffffff, 0xefebe3, 0xece8df, 0xfbfaf7, 0xe2ddd3, 0x1a1917, 0x5d5850, 0x8b857a, 0xe8483b, 0xffffff),
        .highContrast: Palette(0x000000, 0x000000, 0x111111, 0x000000, 0x000000, 0xffffff, 0xffffff, 0xffffff, 0xe6e6e6, 0xffe600, 0x000000),
    ]
    var palette: Palette { Self.palettes[self]! }
    var isLight: Bool { self == .superBeatBoy || self == .daylight }

    var name: String {
        switch self {
        case .standard: "DATALAB"
        case .noirGrime: "NOIR GRIME"
        case .goldbrick: "GOLDBRICK HEAVYWEIGHTS"
        case .superBeatBoy: "SUPER BEAT BOY"
        case .nightDrive: "NIGHT DRIVE"
        case .tapeRoom: "TAPE ROOM"
        case .terminal: "TERMINAL"
        case .crateDigger: "CRATE DIGGER"
        case .daylight: "DAYLIGHT"
        case .highContrast: "HIGH CONTRAST"
        }
    }
    var art: String {
        switch self {
        case .standard: ""
        case .noirGrime: "noir-grime.png"
        case .goldbrick: "goldbrick.png"
        case .superBeatBoy: "super-beat-boy.png"
        case .nightDrive: "night-drive.jpg"
        case .tapeRoom: "tape-room.svg"
        case .terminal: "terminal.svg"
        case .crateDigger: "crate-digger.svg"
        case .daylight: "daylight.svg"
        case .highContrast: "high-contrast.svg"
        }
    }
    /// Copies for other people leave out the Night Drive poster. It can be put back in Application Support/DataLab.
    var artURL: URL? {
        let kept = URL.applicationSupportDirectory.appendingPathComponent("DataLab/" + art)
        return self == .nightDrive && FileManager.default.fileExists(atPath: kept.path) ? kept : Bundle.main.resourceURL?.appendingPathComponent("Themes/" + art)
    }
    /// These two put their own logo in the bottom bar; the rest keep DataLab's.
    var logo: NSImage? { self == .noirGrime || self == .goldbrick ? artURL.flatMap { NSImage(contentsOf: $0) } : nil }
    /// The same faces as `Font.head`.
    var logoFont: NSFont {
        let named: NSFont? = switch self {
        case .standard: NSFont(name: "AvenirNext-Heavy", size: 100)
        case .superBeatBoy: NSFont(name: "VT323", size: 100) ?? NSFont(name: "VT323-Regular", size: 100)
        case .terminal: .monospacedSystemFont(ofSize: 100, weight: .heavy)
        default: NSFont(name: "HelveticaNeue-CondensedBlack", size: 100)
        }
        return named ?? .systemFont(ofSize: 100, weight: .heavy)
    }
    /// The light behind the album name.
    var glow: (color: Color, radius: CGFloat, x: CGFloat) {
        switch self {
        case .nightDrive: (Color(hex: 0x34d8ff).opacity(0.55), 0, 2)
        case .terminal: (Color(hex: 0x39ff6a).opacity(0.5), 6, 0)
        default: (.clear, 0, 0)
        }
    }
}

/// StemLab's three sizes for the waves.
enum WaveSize: String, CaseIterable {
    case narrow, regular, fat
    var name: String { rawValue.capitalized }
    /// One of three values, by size.
    func pick<T>(_ narrow: T, _ regular: T, _ fat: T) -> T { self == .narrow ? narrow : self == .fat ? fat : regular }
}

/// The three buttons that size the waves, drawn like StemLab's.
struct WaveSizePicker: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(WaveSize.allCases, id: \.self) { size in
                let on = Look.shared.waves == size
                if size != .narrow { Rectangle().fill(Color.line).frame(width: 1) }
                Button { Look.shared.waves = size } label: {
                    HStack(spacing: 6) {
                        VStack(spacing: size.pick(2, 2, 1)) {
                            RoundedRectangle(cornerRadius: 1).frame(width: 14, height: size.pick(3, 4, 5.5))
                            RoundedRectangle(cornerRadius: 1).frame(width: 14, height: size.pick(3, 4, 5.5)).opacity(0.55)
                        }
                        Text(size.name).font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12).frame(height: 28)
                    .foregroundStyle(on ? Color.onAccent : .dim).background(on ? Color.accent : .inset).contentShape(Rectangle())
                }
                .buttonStyle(.plain).explain("\(size.name) waves", "Makes every wave in the app \(size.pick("low, so more songs fit on the screen", "a medium height", "tall, with the most detail")). Your choice is kept when you quit.").help("\(size.name) waves").accessibilityLabel("\(size.name) waves").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(height: 28).clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line)).fixedSize()
    }
}

/// The theme and wave size in use. They are kept after quitting.
@Observable final class Look {
    static let shared = Look()
    private(set) var theme = Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .standard
    var waves = WaveSize(rawValue: UserDefaults.standard.string(forKey: "waves") ?? "") ?? .regular {
        didSet { UserDefaults.standard.set(waves.rawValue, forKey: "waves") }
    }
    /// The legend is open.
    var legend = false
    /// Counts the changes, so each one plays its pop-up.
    private(set) var changes = 0

    @MainActor func start() {
        if let font = Bundle.main.resourceURL?.appendingPathComponent("Themes/VT323-Regular.ttf") {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        }
        dress()
    }
    @MainActor func next() {
        let all = Theme.allCases
        theme = all[(all.firstIndex(of: theme)! + 1) % all.count]
        UserDefaults.standard.set(theme.rawValue, forKey: "theme")
        changes += 1
        dress()
    }
    @MainActor private func dress() { NSApp.appearance = NSAppearance(named: theme.isLight ? .aqua : .darkAqua) }
}

extension Color {
    private static var now: Theme { Look.shared.theme }
    static var bg: Color { now.palette.bg }
    static var panel: Color { now.palette.panel }
    static var panel2: Color { now.palette.panel2 }
    static var inset: Color { now.palette.inset }
    static var row: Color { now.palette.row }
    static var line: Color { now.palette.line }
    static var ink: Color { now.palette.ink }
    static var dim: Color { now.palette.dim }
    static var faint: Color { now.palette.faint }
    static var accent: Color { now.palette.accent }
    static var onAccent: Color { now.palette.onAccent }
    /// Names not filled in yet, and the picked row.
    static var ghost: Color { now == .standard ? Color(hex: 0x4a4741) : faint.opacity(0.6) }
    static var picked: Color { now == .standard ? Color(hex: 0x2a2a2e) : panel2 }
    /// The play button while playing: turned inside out in the themes.
    static var playing: Color {
        switch now {
        case .standard: accent
        case .daylight: .white
        case .superBeatBoy: bg
        default: .black
        }
    }
    static var onPlaying: Color { now == .standard ? onAccent : accent }

    // How a song compares. These mean something, so they stay the same in every theme, only darker on the light ones.
    private static func shade(_ dark: UInt32, _ daylight: UInt32, _ beatBoy: UInt32) -> Color {
        Color(hex: now == .daylight ? daylight : now == .superBeatBoy ? beatBoy : dark)
    }
    static var quiet: Color { shade(0x5ec8e8, 0x2f66a8, 0x0b3a66) }
    static var even: Color { shade(0x7fd19a, 0x28763f, 0x14501a) }
    static var hot: Color { shade(0xf2b33d, 0xa8560f, 0x6b3a00) }
    static var veryHot: Color { shade(0xff5c4f, 0xc22a1e, 0x7a0f0f) }

    /// The heat of a moment: how many LU it is over the album's loudness. Blue is quieter, green is level, then yellow, orange and red.
    static func heat(_ over: Double) -> Color {
        let colors: [UInt32] = now == .daylight ? [0x1d3f86, 0x3b7fc4, 0x2f8f4e, 0xa08a12, 0xc4681a, 0xc22a1e]
            : now == .superBeatBoy ? [0x0b2a5e, 0x0b4a7a, 0x14501a, 0x4f4a00, 0x7a3a00, 0x8a0f0f]
            : [0x2c4fb0, 0x5795db, 0x55b56a, 0xc2b04c, 0xe8923a, 0xe0453a]
        let stops = [-8, -3, 0, 1.5, 2.5, 4]
        guard over > stops[0] else { return Color(hex: colors[0]) }
        guard let i = stops.indices.dropLast().last(where: { stops[$0] <= over }), over < stops[i + 1] else { return Color(hex: colors[5]) }
        let part = (over - stops[i]) / (stops[i + 1] - stops[i])
        func mix(_ shift: UInt32) -> Double {
            let a = Double(colors[i] >> shift & 255), b = Double(colors[i + 1] >> shift & 255)
            return (a + (b - a) * part) / 255
        }
        return Color(red: mix(16), green: mix(8), blue: mix(0))
    }
}

extension Font {
    /// Titles and the app's name.
    static func head(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        switch Look.shared.theme {
        case .standard: .custom("Avenir Next", size: size).weight(weight)
        case .superBeatBoy: .custom("VT323", size: size * 1.2)
        case .terminal: .system(size: size * 0.86, weight: weight, design: .monospaced)
        default: .custom("HelveticaNeue-CondensedBlack", size: size)
        }
    }
    /// Small headings in capitals.
    static func label(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        switch Look.shared.theme {
        case .superBeatBoy: .custom("VT323", size: size * 1.3)
        case .terminal: .system(size: size, weight: weight, design: .monospaced)
        default: .system(size: size, weight: weight)
        }
    }
}

/// The logo in the bottom bar. A click opens the legend and Shift-click goes to the next theme, the same as in StemLab.
struct ThemeLogo: View {
    @State private var over = false

    var body: some View {
        let look = Look.shared
        Group {
            if let logo = look.theme.logo {
                Image(nsImage: logo).resizable().interpolation(.high).scaledToFit().frame(height: 60)
            } else {
                // The name is as tall as the icon. In a small window both shrink together.
                let name = NameShape(font: look.theme.logoFont), shape = name.bounds.width / name.bounds.height
                GeometryReader { geo in
                    let tall = geo.size.height
                    HStack(spacing: tall * 0.16) {
                        // The icon has a clear edge around it, so it is drawn larger than the space it takes.
                        Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                            .frame(width: tall * 1024 / 824, height: tall * 1024 / 824).frame(width: tall, height: tall)
                        name.frame(width: tall * shape, height: tall)
                    }
                }
                .aspectRatio(1.16 + shape, contentMode: .fit).frame(maxHeight: 64)
            }
        }
        .frame(height: 64)
        .background { RoundedRectangle(cornerRadius: 8).fill(over ? Color.panel2 : .clear).padding(-5) }
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .overlay { LogoClick { shift in if shift { look.next() } else { look.legend.toggle() } } }
        .explain("DataLab", "Click the logo for the legend, which explains every button, number and color. Shift-click it to go to the next theme.").help("Click for the legend, Shift-click to change the theme")
        .accessibilityElement(children: .ignore).accessibilityLabel("DataLab logo").accessibilityAddTraits(.isButton)
        .accessibilityValue("Theme: \(look.theme == .standard ? "standard" : look.theme.name)")
        .accessibilityHint("Opens the legend").accessibilityAction { look.legend.toggle() }.accessibilityAction(named: "Next theme") { look.next() }
    }
}

/// The app's name as an outline, so the letters themselves fill its frame from top to bottom.
private struct NameShape: Shape {
    private let outline: CGPath
    var bounds: CGRect { outline.boundingBoxOfPath }

    init(font: NSFont) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "DATALAB", attributes: [.font: font]))
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            for i in 0..<CTRunGetGlyphCount(run) {
                var glyph = CGGlyph(), at = CGPoint.zero
                CTRunGetGlyphs(run, CFRange(location: i, length: 1), &glyph)
                CTRunGetPositions(run, CFRange(location: i, length: 1), &at)
                if let letter = CTFontCreatePathForGlyph(font, glyph, nil) { path.addPath(letter, transform: .init(translationX: at.x, y: at.y)) }
            }
        }
        outline = path
    }
    func path(in rect: CGRect) -> Path {
        let b = bounds
        return Path(outline).applying(CGAffineTransform(translationX: -b.minX, y: -b.maxY)
            .concatenating(.init(scaleX: rect.width / b.width, y: -rect.height / b.height))
            .concatenating(.init(translationX: rect.minX, y: rect.minY)))
    }
}

/// Runs its action on a click, saying whether Shift was held down.
private struct LogoClick: NSViewRepresentable {
    let action: @MainActor (Bool) -> Void

    final class Catcher: NSView {
        var action: (@MainActor (Bool) -> Void)?
        override func mouseDown(with event: NSEvent) {
            action?(event.modifierFlags.contains(.shift))
        }
    }
    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }
}

/// The big logo that pops up over the window when the theme changes.
struct ThemeSplash: View {
    @State private var showing = false

    var body: some View {
        let look = Look.shared
        ZStack {
            if showing { SplashPage(theme: look.theme).id(look.changes) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .task(id: look.changes) {
            guard look.changes > 0 else { return }
            showing = true
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showing = false }
        }
    }
}

/// StemLab's pop-up as it is there: a small web page, so its animated art plays the same way.
private struct SplashPage: NSViewRepresentable {
    let theme: Theme

    final class Page: WKWebView {
        override var acceptsFirstResponder: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Page {
        let page = Page(frame: .zero, configuration: WKWebViewConfiguration())
        page.setValue(false, forKey: "drawsBackground")
        page.loadHTMLString(html, baseURL: nil)
        return page
    }
    func updateNSView(_ page: Page, context: Context) {}

    private func inline(_ url: URL?, _ type: String) -> String {
        "data:\(type);base64," + ((url.flatMap { try? Data(contentsOf: $0) })?.base64EncodedString() ?? "")
    }
    private var html: String {
        let art: String
        let bare = theme == .nightDrive && !FileManager.default.fileExists(atPath: theme.artURL?.path ?? "")
        if theme == .standard || bare {
            let icon = NSApp.applicationIconImage.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:])
            art = "<div class='def'><img src='data:image/png;base64,\(icon?.base64EncodedString() ?? "")'>\(bare ? "" : "<b>DATALAB</b>")</div>" + (bare ? "<b class='cap'>\(theme.name)</b>" : "")
        } else if theme.art.hasSuffix("svg") {
            art = "<div class='lg'>" + ((theme.artURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? "") + "</div>"
        } else {
            let type = theme.art.hasSuffix("jpg") ? "image/jpeg" : "image/png"
            let caption = theme == .nightDrive || theme == .superBeatBoy ? "<b class='cap'>\(theme.name)</b>" : ""
            art = "<div class='lg' style=\"background-image:url(\(inline(theme.artURL, type)))\"></div>" + caption
        }
        let font = theme == .superBeatBoy || theme == .terminal
            ? "@font-face{font-family:VT323;src:url(\(inline(Bundle.main.resourceURL?.appendingPathComponent("Themes/VT323-Regular.ttf"), "font/ttf")))}" : ""
        return """
        <!doctype html><meta charset="utf-8"><style>\(font)
        html,body{margin:0;height:100%;background:transparent;overflow:hidden}
        #s{position:fixed;inset:0;display:flex;align-items:center;justify-content:center;background:rgba(0,0,0,.78);opacity:0;animation:skinFade 1.6s ease forwards}
        .wrap{display:flex;flex-direction:column;align-items:center;gap:26px;animation:skinPop 1.6s cubic-bezier(.2,.8,.2,1) forwards}
        .lg{width:min(560px,70vw);height:min(440px,55vh);background:center/contain no-repeat} .lg>svg{width:100%;height:100%}
        .cap{font:italic 900 64px/1 "HelveticaNeue-CondensedBlack","Arial Black",Impact,sans-serif;letter-spacing:.04em;color:#ff2d8a;transform:skew(-8deg) rotate(-4deg);text-shadow:4px 3px 0 rgba(52,216,255,.75),0 0 22px rgba(255,45,138,.75)}
        .def{display:flex;flex-direction:column;align-items:center;gap:12px} .def img{width:220px;height:220px}
        .def b{font:700 34px "Avenir Next";letter-spacing:.2em;color:#f1ede4}
        .nd .lg{width:min(400px,46vh);height:auto;aspect-ratio:452/440;background-size:cover;border-radius:10px;box-shadow:0 0 70px rgba(255,45,138,.5)}
        .dl#s{background:rgba(247,245,240,.85)} .sb#s{background:rgba(155,188,15,.92)}
        .sb .lg{width:min(360px,40vh);height:min(360px,40vh)}
        .sb .cap{font:400 76px/1 VT323,monospace;color:#0f380f;transform:none;text-shadow:4px 4px 0 #8bac0f;letter-spacing:.06em}
        @keyframes skinFade{0%{opacity:0}12%{opacity:1}72%{opacity:1}100%{opacity:0}}
        @keyframes skinPop{0%{transform:scale(.82)}18%{transform:scale(1.03)}30%{transform:scale(1)}100%{transform:scale(1.04)}}
        @media (prefers-reduced-motion:reduce){.wrap{animation:none}}
        </style><div id="s" class="\(theme.rawValue)"><div class="wrap">\(art)</div></div>
        """
    }
}
