import DataLabCore
import SwiftUI

/// StemLab's legend for DataLab: every control and color, and what it does. A click on the logo opens and closes it.
/// It leaves the bottom bar free, so the play button and the logo stay in reach.
struct LegendLayer: View {
    var body: some View {
        if Look.shared.legend {
            ZStack {
                Color.black.opacity(0.7).contentShape(Rectangle()).onTapGesture { Look.shared.legend = false }
                LegendCard().frame(maxWidth: 1040, maxHeight: 760).padding(20)
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Legend").accessibilityAddTraits(.isModal)
        }
    }
}

private enum Chapter: String, CaseIterable {
    case does = "What it does", top = "Top bar", rows = "Song rows", colors = "Colors", meters = "Output meters", detail = "Song detail"
    case compare = "Compare", waves = "Bottom waves", bar = "Bottom bar", export = "Export", keys = "Keyboard"

    var icon: String {
        switch self {
        case .does: "music.note.list"
        case .top: "rectangle.topthird.inset.filled"
        case .rows: "list.bullet"
        case .colors: "paintpalette"
        case .meters: "chart.bar.fill"
        case .detail: "sidebar.right"
        case .compare: "tablecells"
        case .waves: "waveform"
        case .bar: "rectangle.bottomthird.inset.filled"
        case .export: "square.and.arrow.up"
        case .keys: "keyboard"
        }
    }
}

private struct LegendCard: View {
    @State private var at = Chapter.does
    /// Where each chapter starts on the page.
    @State private var tops: [Chapter: Double] = [:]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.line)
            ScrollViewReader { page in
              HStack(spacing: 0) {
                ScrollView { chapters(page) }.scrollIndicators(.never).frame(width: 190)
                Divider().overlay(Color.line)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Chapter.allCases, id: \.self) { chapter in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(chapter == .does ? "What DataLab does" : chapter.rawValue).font(.head(18, .bold)).accessibilityAddTraits(.isHeader)
                                section(chapter)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 20).id("page " + chapter.rawValue)
                            .onGeometryChange(for: Double.self) { $0.frame(in: .named("page")).minY } action: { tops[chapter] = $0 }
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 20).coordinateSpace(.named("page"))
                }
                .onScrollGeometryChange(for: Chapter.self) { [tops] view in
                    Chapter.allCases.last { tops[$0].map { $0 <= view.contentOffset.y + 40 } == true } ?? .does
                } action: { at = $1 }
              }
            }
        }
        .foregroundStyle(Color.ink).background(Color.panel, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.line))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
        .contentShape(Rectangle()).onTapGesture {}   // a click on the card doesn't close it
    }

    private var header: some View {
        HStack(spacing: 14) {
            if let logo = Look.shared.theme.logo { Image(nsImage: logo).resizable().interpolation(.high).scaledToFit().frame(height: 38) }
            else { Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 42, height: 42) }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 10) {
                    Text("THE LEGEND OF DATALAB").font(.head(20, .heavy)).tracking(1.5).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(Look.shared.theme == .standard ? Color.ink : .accent)
                    Text("Version \(Updater.version)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Color.dim).fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 2).overlay(Capsule().strokeBorder(Color.line))
                }
                Text("Every button, number and color, and what it does.").font(.system(size: 12.5)).foregroundStyle(Color.faint)
            }
            Spacer(minLength: 0)
            Button("Close") { Look.shared.legend = false }.keyboardShortcut(.cancelAction).buttonStyle(LabButton())
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private func chapters(_ page: ScrollViewProxy) -> some View {
        VStack(spacing: 2) {
            ForEach(Chapter.allCases, id: \.self) { chapter in
                let on = at == chapter
                Button { withAnimation(.easeOut(duration: 0.25)) { page.scrollTo("page " + chapter.rawValue, anchor: .top) } } label: {
                    HStack(spacing: 9) {
                        Image(systemName: chapter.icon).font(.system(size: 12)).frame(width: 18)
                        Text(chapter.rawValue).font(.system(size: 13))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8).foregroundStyle(on ? Color.onAccent : .dim)
                    .background(on ? Color.accent : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(10)
    }

    // MARK: The pages

    @ViewBuilder private func section(_ chapter: Chapter) -> some View {
        switch chapter {
        case .does:
            note("Drop in the songs of an album and hear how they run together. The list is never saved, so quitting clears it. Your files change only when you save info, rename or number them, or move songs that already have a track number saved.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10, alignment: .top)], spacing: 10) {
                step("square.and.arrow.down", "Drop", "MP3 and WAV files or whole folders, in the window or on the Dock icon.")
                step("arrow.up.arrow.down", "Order", "Drag songs up and down, and play them back to back.")
                step("chart.bar.xaxis", "Match", "See which songs are too loud, too quiet or off in tone.")
                step("square.and.arrow.up", "Export", "Number the files, or make CD, MP3 or 24-bit copies, or a YouTube video.")
            }
        case .top:
            items {
                item("Album cover", "Click to see it large, or to pick one if there is none. Right-click to change it, or drop a picture on it. It is saved into every song.") {
                    if let cover = NSApp.applicationIconImage { Image(nsImage: cover).resizable().frame(width: 34, height: 34) }
                }
                item("Album and artist name", "Click to edit. Return saves the name into every song. It is blank when the files don't have one.") { Text("Album name").font(.head(20, .heavy)).lineLimit(1) }
                item("Genre and year", "Saved into every song, like the names. Type a genre or pick one from the arrow. The video shows both under the artist.") { chip("Hip-Hop") }
                item("Album Info", "Fills in the same artist, album, year and so on for every song at once.") { chip("Album Info…") }
                item("Number Files", "Puts each song's place at the start of its file name, and replaces an old number. Undo Numbering puts the names back.") { chip("Number Files…") }
                item("Help", "Turns the mouse into a question mark. Point at anything to see what it does, the range to aim for and how to fix it. Esc leaves.") { chip("?") }
                item("Album average", "How loud all the songs are, played as one album. Skits are left out.") { figure("-9.8", "LUFS", .ink) }
            }
        case .rows:
            items {
                item("Play this song", "Plays or pauses it. The run goes on with the next song after it.") { Image(systemName: "play.fill").foregroundStyle(Color.dim) }
                item("Song name", "Drag the row by it to change the order. Double-click to play. Right-click for more, such as Remove from List.") { Text("1. Song name").font(.system(size: 14, weight: .semibold)) }
                item("Rename or edit info", "Changes the file name and the info inside the file, such as artist, key and BPM.") { Image(systemName: "pencil").foregroundStyle(Color.dim) }
                item("Heat wave", "Taller is louder. Click or drag in it to move the playhead. Colors, below, says what they mean.") { SampleWave() }
                item("BPM and key", "Read from the file's info, or worked out from the sound when the file has none.") { mono("128 Dm") }
                item("DIFF", "How much louder or quieter the song is than the middle of the list, in LU.") { mono("-0.1", .even) }
                item("LUFS", "How loud the whole song is. Closer to 0 is louder.") { mono("-10.1") }
                item("Skit", "Left out of the album average, and not held against the others. Right-click a song and pick Remove from Album Average.") { Text("[skit]").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.veryHot) }
                item("Loud and quiet", "With the song detail open, these mark songs more than 1 LU away from the middle of the list.") {
                    HStack(spacing: 6) { flag("LOUD", .hot); flag("QUIET", .quiet) }
                }
            }
        case .colors:
            note("The waves are colored by how loud each moment is against the album average. Numbers are colored by how well the song fits the rest of the list. They mean the same in every theme.")
            items {
                item("Waves", "Blue is quieter than the album average, green matches it, and yellow, orange and red are louder.") {
                    VStack(spacing: 4) {
                        LinearGradient(colors: stride(from: -8.0, through: 4, by: 0.5).map(Color.heat), startPoint: .leading, endPoint: .trailing)
                            .frame(height: 12).clipShape(RoundedRectangle(cornerRadius: 3))
                        HStack { Text("quieter"); Spacer(); Text("louder") }.font(.system(size: 10)).foregroundStyle(Color.faint)
                    }
                    .frame(width: 130)
                }
                item("Green number", "Fits. For loudness that is within 1 LU of the middle of the list.") { mono("+0.4", .even) }
                item("Blue number", "Quieter or lower than the rest.") { mono("-4.6", .quiet) }
                item("Amber number", "A little too loud or too high. For loudness that is 1 to 2 LU over the middle.") { mono("+1.6", .hot) }
                item("Red number", "Much too loud or too high. For loudness that is more than 2 LU over. A red peak is above 0 dBTP, where it distorts.") { mono("+2.8", .veryHot) }
                item("Faded wave", "A skit. The gray ends of a wave are what you trimmed off.") { SampleWave().opacity(0.4) }
            }
        case .meters:
            note("These sit beside the list while the song detail is closed.")
            items {
                item("Output level", "The level going out right now, left and right. Green is safe, amber is close to the top and red is at the limit.") {
                    HStack(spacing: 3) {
                        ForEach([34.0, 30], id: \.self) { tall in
                            LinearGradient(stops: [.init(color: .even, location: 0), .init(color: .even, location: 0.7), .init(color: .hot, location: 0.9), .init(color: .veryHot, location: 1)], startPoint: .bottom, endPoint: .top)
                                .frame(width: 9, height: 38).mask(alignment: .bottom) { Rectangle().frame(height: tall) }
                        }
                    }
                }
                item("Loudness now", "The last 3 seconds. Watch it across a change between songs: a big jump is what a listener notices.") { figure("-9.3", "LUFS", .ink) }
                item("This instant", "The last 0.4 seconds. It jumps with every hit.") { figure("-9.5", "LUFS", .ink) }
                item("Whole song and Song peak", "The average loudness of the song that is playing, and its highest sample.") { figure("-0.3", "dBFS", .ink) }
                item("Width", "The sides against the center for the whole song. Closer to 0 is wider, and a big minus is close to mono.") { figure("-15.1", "dB", .ink) }
                item("Bass", "The bass against the middle of the list. Plus is hotter, minus is quieter.") { figure("+0.8", "dB", .ink) }
            }
        case .detail:
            note("Click or drag the handle beside the list to open it. It shows the picked song.")
            items {
                item("Gain", "How far to turn the song up or down to match the middle of the list. The arrow says which way.") { mono("↑1.0", .even) }
                item("Peak", "The highest point the sound reaches, counting what happens between samples. Aim for -1.0 dBTP or lower.") { mono("+0.2", .veryHot) }
                item("Trim", "Leaves an intro or outro out of every reading. The file, playback and exports stay whole.") { chip("Trim") }
                item("Tonal map", "The song's tone over the range your list sits in. Orange is too hot there, blue is too quiet.") {
                    HStack(spacing: 4) { ForEach([Color.quiet, .ink, .hot], id: \.self) { Capsule().fill($0).frame(width: 30, height: 3) } }
                }
                item("Stereo width", "How far each tone range spreads from the center. The upright marks show the middle of the list.") {
                    ZStack {
                        RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [.quiet, .even, .quiet], startPoint: .leading, endPoint: .trailing)).frame(width: 70, height: 12)
                        HStack(spacing: 50) { Rectangle().frame(width: 2, height: 18); Rectangle().frame(width: 2, height: 18) }
                    }
                }
            }
        case .compare:
            items {
                item("Loudness and Peak", "The whole song's loudness in LUFS, and its highest true peak in dBTP.") { mono("-10.1  -0.3") }
                item("Punch", "How far the peaks stand above the loudest 3 seconds. Low means squashed by limiting.") { mono("8.2") }
                item("Range", "How far apart the quiet and loud parts are, in LU.") { mono("4.5") }
                item("Tone columns", "Each range of tone against the middle of the list, in dB. Plus is hotter, minus is quieter.") { mono("+0.8", .even) }
                item("Skit", "Tick it to leave the song out of the album average.") { Image(systemName: "checkmark.square.fill").foregroundStyle(Color.accent) }
                item("What stands out", "Everything worth a look, with what to do about it. A red dot is far out, an amber one a little.") {
                    HStack(spacing: 8) { Circle().fill(Color.veryHot).frame(width: 9); Circle().fill(Color.hot).frame(width: 9) }
                }
            }
        case .waves:
            items {
                item("The whole run", "Every song back to back. Click or drag to jump anywhere, and the picked song follows.") { SampleWave() }
                item("Time on the playhead", "Counts from the start of the project, or from the start of the side.") { mono("5:47") }
                item("Side A / B", "Splits the run into the two sides of a record or tape, with the time of each. Pick where side A ends, or leave it on the most even split. While it is on, Export can make one file for each side.") { chip("Side A / B") }
                item("Hear Next Change", "Plays the last 10 seconds of this song straight into the next one.") { chip("Hear Next Change") }
                item("Compare", "Swaps the list for a table of how the songs measure up. Song List goes back.") { chip("Compare") }
                item("Narrow, Regular, Fat", "How tall every wave is drawn. Your choice is kept when you quit.") { chip("Regular") }
            }
        case .bar:
            items {
                item("Logo", "Click it for this legend. Shift-click it for the next theme.") { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34) }
                item("Play controls", "Previous song, play or pause, and next song.") {
                    HStack(spacing: 9) {
                        Image(systemName: "backward.end.fill").font(.system(size: 11))
                        Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(Color.onAccent).frame(width: 30, height: 30).background(Color.accent, in: Circle())
                        Image(systemName: "forward.end.fill").font(.system(size: 11))
                    }
                }
                item("Project time", "Where the playhead is in the whole run, and how long all the songs are together.") { mono("5:47 / 25:57") }
                item("Export", "Makes numbered copies or a YouTube video in a new folder. See Export below.") { chip("Export…") }
            }
        case .export:
            note("Pick a place, and DataLab makes a new folder there (teasers go in without one) with the songs numbered in order, their info and cover, and the artwork as its own file. Your own files are not changed.")
            items {
                item("24-bit WAV", "Best quality, and already picked when the window opens. Keeps each song's sample rate.") { mono("WAV 24") }
                item("CD WAV", "16-bit, 44.1 kHz. Ready for CD burning software.") { mono("WAV 16") }
                item("High Quality MP3", "320 kbps. Songs that are already MP3s are copied as they are.") { mono("MP3 320") }
                item("YouTube Video", "One MP4 of all the songs with the cover, a wave that moves with the sound, and each song's title, artist, genre and year. Set the genre and year in the top bar. The background breathes with the bass, and the cover kicks the old title away at each song change. Colors come from the cover. Pick Wide, Square or Tall. Each song is a chapter in the file, and a thumbnail is saved beside it, with the progress bar shown at 30%.") { mono("MP4") }
                item("Upload to YouTube as Private", "Sends the finished video to your channel with the title, track list and thumbnail filled in. Only you can see it until you change that in YouTube Studio. The first time, it walks you through a free key from Google. The key and sign-in are kept in the Mac's keychain. Google ends the sign-in after a week, so sign in again when it asks. The key stays.") {
                    Image(systemName: "checkmark.square.fill").foregroundStyle(Color.accent)
                }
                item("Keep a copy on this Mac", "Shows once you're signed in to YouTube. Off unless you tick it, so the video is made in a temporary place and removed once YouTube has it. Tick it to also save the video, thumbnail and track list in a folder you choose. If the upload doesn't finish, you can try again or save the video.") {
                    Image(systemName: "square").foregroundStyle(Color.accent)
                }
                item("Social Teaser", "A short MP4 of a song's most hype part, for one song or one for every song. Tick Tall (1080 × 1920) for TikTok, Reels and Shorts, Square (1080 × 1080) for feed posts, or both to get one of each. They are saved right in the place you pick, with Tall or Square in the name. Pick the look: Cover has the song name at the top, the cover in the middle and the artist and message below, Poster fills the picture with the cover, and Record spins it as a large record under the words, with a tone arm on the right. Pick about 15, 30 or 60 seconds, cut to whole bars. Type a message such as Out Now or Coming Soon, and a site, which stays on screen for the whole video. Either can be empty. They are kept until you quit.") { mono("9:16  1:1") }
                item("The teaser's part", "DataLab looks for where a song is loud and busy, lifts over what came before, and comes back like a hook. Play it to hear it and see the preview move. Next Best tries the other good parts, or drag the box on the wave. It lands on the nearest beat.") {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accent, lineWidth: 2).frame(width: 26, height: 16)
                }
                item("All songs as one file", "Works with all three sound file types. Tick it to join the whole list into one file, such as for YouTube. The track list's start times can be pasted into a YouTube description as chapters.") {
                    HStack(spacing: 6) { Image(systemName: "checkmark.square.fill").foregroundStyle(Color.accent); mono("1 file") }
                }
                item("Side A and Side B as two files", "The same box when Side A / B is on, with one file for each side, for a vinyl or cassette master. Either way the songs run back to back at their own level, and trims are not cut.") {
                    HStack(spacing: 6) { Image(systemName: "checkmark.square.fill").foregroundStyle(Color.accent); mono("A  B") }
                }
            }
        case .keys:
            items {
                item("Play or pause", nil) { keys("Space") }
                item("Previous or next song", nil) { keys("⌘", "←", "→") }
                item("Move the picked songs up or down", nil) { keys("⌘", "↑", "↓") }
                item("Hear the next change", nil) { keys("⌘", "J") }
                item("Remove the picked songs from the list", "The files stay on your Mac.") { keys("Delete") }
                item("Add songs", nil) { keys("⌘", "O") }
                item("Export", nil) { keys("⌘", "E") }
                item("Rename or edit info", nil) { keys("⌘", "I") }
                item("Album Info", nil) { keys("⇧", "⌘", "I") }
                item("Song detail", nil) { keys("⌘", "D") }
                item("Compare", nil) { keys("⌘", "K") }
                item("Help", nil) { keys("⌘", "?") }
                item("Next theme", "NOIR GRIME, GOLDBRICK HEAVYWEIGHTS, SUPER BEAT BOY, NIGHT DRIVE, TAPE ROOM, TERMINAL, CRATE DIGGER, DAYLIGHT, HIGH CONTRAST, then back. Your pick stays after you quit.") { keys("⇧", "click logo") }
                item("Close", "This legend, the large cover or help.") { keys("Esc") }
            }
        }
    }

    // MARK: The parts

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 620, alignment: .leading)
    }
    private func items(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 1, content: rows).background(Color.line).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
    }
    /// A small copy of the thing itself, with its name and what it does.
    private func item(_ title: String, _ text: String?, @ViewBuilder _ picture: () -> some View) -> some View {
        HStack(spacing: 16) {
            picture().frame(width: 150).frame(minHeight: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                if let text { Text(text).font(.system(size: 13)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, text == nil ? 7 : 10).background(Color.row).accessibilityElement(children: .combine)
    }
    private func step(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(Color.accent).frame(width: 40, height: 40)
                .background(Color.panel2, in: RoundedRectangle(cornerRadius: 10))
            Text(title).font(.head(15, .bold))
            Text(text).font(.system(size: 12.5)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading).background(Color.row, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line)).accessibilityElement(children: .combine)
    }
    private func chip(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).fixedSize().padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.panel2, in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.line))
    }
    private func flag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 9, weight: .bold)).foregroundStyle(Color.bg).padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(color, in: RoundedRectangle(cornerRadius: 3))
    }
    private func mono(_ text: String, _ color: Color = .ink) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(color).fixedSize()
    }
    private func figure(_ text: String, _ unit: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(text).font(.system(size: 18, weight: .semibold, design: .monospaced)).foregroundStyle(color)
            Text(unit).font(.system(size: 10)).foregroundStyle(Color.faint)
        }
        .fixedSize()
    }
    private func keys(_ names: String...) -> some View {
        HStack(spacing: 4) {
            ForEach(names, id: \.self) { name in
                Text(name).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).fixedSize().padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.panel2, in: RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.line))
            }
        }
    }
}

/// A made-up wave in the real colors: a quiet start, a level middle and a loud part.
private struct SampleWave: View {
    var body: some View {
        let _ = Look.shared.theme
        Canvas { context, size in
            let count = Int(size.width / 3)
            for i in 0..<count {
                let t = Double(i) / Double(count), over = t < 0.2 ? -7 + t * 20 : t < 0.6 ? 0.2 : t < 0.85 ? 3 : -4
                let h = max(3, size.height * min(1, 0.72 + over * 0.07) * (0.75 + 0.25 * abs(sin(Double(i) * 1.7))))
                context.fill(Path(CGRect(x: Double(i) * 3, y: (size.height - h) / 2, width: 2, height: h)), with: .color(.heat(over)))
            }
        }
        .frame(width: 130, height: 30)
    }
}
