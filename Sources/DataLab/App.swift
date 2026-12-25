import AppKit
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    func applicationDidFinishLaunching(_ note: Notification) {
        Look.shared.start()
        Updater.shared.start()
        NSWindow.allowsAutomaticWindowTabbing = false
        if alone { UploadScratch.clear() }
    }
    /// Another open copy may be uploading from there.
    private var alone: Bool { NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").count < 2 }
    func applicationWillTerminate(_ note: Notification) { if alone { UploadScratch.clear() } }
    // Songs dropped on the Dock icon or opened from Finder. macOS can hand over one drop in parts (a file still marked
    // as downloaded comes by itself), so they are gathered for a moment and sorted together.
    private var arriving: [URL] = []
    func application(_ app: NSApplication, open urls: [URL]) {
        if arriving.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                model.add(arriving)
                arriving = []
            }
        }
        arriving += urls
    }
    // Finishes saving a name typed at the top before quitting.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        var now = true, waiting = false
        model.open {
            now = false
            if waiting { app.reply(toApplicationShouldTerminate: true) }
        }
        waiting = now
        return now ? .terminateLater : .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

@main
struct DataLabApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("DataLab", id: "main") {
            ContentView(model: delegate.model).frame(minWidth: 900, minHeight: 770)
        }
        .defaultSize(width: 1120, height: 850)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await Updater.shared.check(asked: true) } }.disabled(Updater.shared.checking)
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Songs…") { addSongs(delegate.model) }.keyboardShortcut("o")
                ExportCommand(model: delegate.model)
            }
            CommandGroup(replacing: .help) {
                Button("Explain What I Point At") { Help.shared.toggle() }.keyboardShortcut("?")
                Button("Legend") { Help.shared.stop(); Look.shared.legend.toggle() }
            }
            CommandMenu("Songs") { SongCommands(model: delegate.model) }
        }
    }
}

struct ExportCommand: View {
    let model: Model
    var body: some View {
        Button("Export…") { model.open { model.exporting = true } }.keyboardShortcut("e").disabled(model.songs.isEmpty || model.busy)
    }
}

struct SongCommands: View {
    let model: Model
    var body: some View {
        // Off while a name or info is being typed, so the arrow shortcuts move the cursor instead.
        Group {
            Button("Rename or Edit Info…") { model.editSelected() }.keyboardShortcut("i")
                .disabled(model.selection.count != 1)
            Button("Album Info…") { model.open { model.albumInfo = true } }.keyboardShortcut("i", modifiers: [.command, .shift]).disabled(model.songs.isEmpty)
            Button(model.comparing ? "Show Song List" : "Compare Songs") { model.comparing.toggle() }.keyboardShortcut("k").disabled(model.songs.isEmpty)
            Button(model.detail ? "Hide Song Detail" : "Show Song Detail") { model.detail.toggle() }.keyboardShortcut("d").disabled(model.songs.isEmpty || model.comparing)
            Button("Number Files…") { model.open { model.numbering = true } }.disabled(model.songs.isEmpty)
            Button("Undo Numbering") { model.open { model.undoNumbers() } }.disabled(model.undoNumbering.isEmpty)
            Button(model.skitTitle(model.selection)) { model.flipSkit(model.selection) }.disabled(model.selection.isEmpty)
            Divider()
            Button("Move Up") { model.nudge(-1) }.keyboardShortcut(.upArrow, modifiers: .command)
            Button("Move Down") { model.nudge(1) }.keyboardShortcut(.downArrow, modifiers: .command)
            Divider()
            Button("Next Song") { model.step(1) }.keyboardShortcut(.rightArrow, modifiers: .command)
            Button("Previous Song") { model.step(-1) }.keyboardShortcut(.leftArrow, modifiers: .command)
            Button("Hear Next Change") { model.hearCurrentChange() }.keyboardShortcut("j")
        }
        .disabled(model.busy)
    }
}

@MainActor func addSongs(_ model: Model) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = true
    panel.allowedContentTypes = [.audio, .folder]
    if panel.runModal() == .OK { model.add(panel.urls) }
}
