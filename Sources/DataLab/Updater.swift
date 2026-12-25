import AppKit
import DataLabCore
import Security
import SwiftUI

/// Looks for a newer DataLab on GitHub, once at launch and from the menu. Nothing is downloaded until Update is pressed.
@Observable @MainActor final class Updater {
    enum State: Equatable { case none, found(Update), loading(Update), ready(Update), failed(Update, String) }
    static let shared = Updater()
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// Another place can stand in for testing; what it offers still has to carry DataLab's signature.
    private static let feed = ProcessInfo.processInfo.environment["DATALAB_FEED"].flatMap(URL.init(string:))
        ?? URL(string: "https://github.com/billbeats/datalab/releases/latest/download/latest.json")!

    private(set) var state = State.none
    private(set) var checking = false

    func start() {
        Task {
            try? await Task.sleep(for: .seconds(3))
            await check(asked: false)
        }
    }

    func check(asked: Bool) async {
        switch state {
        case .loading, .ready: return
        default: break
        }
        guard !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let update = try await Update.read(Self.get(Self.feed), signature: Self.get(URL(string: Self.feed.absoluteString + ".sig")!))
            if update.isNewer(than: Self.version), update.runs(on: ProcessInfo.processInfo.operatingSystemVersion) {
                state = .found(update)
            } else if asked {
                say("DataLab is up to date", update.isNewer(than: Self.version)
                    ? "Version \(update.version) is out, but it needs macOS \(update.macos) or later." : "You have the newest version, \(Self.version).")
            }
        } catch {
            if asked { say("Couldn't check for updates", error is Update.Problem ? "The update information isn't signed by DataLab, so it was ignored." : "Check your internet connection and try again.") }
        }
    }

    func install(_ update: Update) {
        state = .loading(update)
        Task {
            do {
                let data = try await Self.get(URL(string: update.file, relativeTo: Self.feed)!)
                try await Self.swap(data, for: update)
                state = .ready(update)
            } catch let problem as Trouble {
                state = .failed(update, problem.text)
            } catch is Update.Problem {
                state = .failed(update, "The download didn't arrive whole, so nothing was changed.")
            } catch {
                state = .failed(update, "The update couldn't be downloaded. Check your internet connection.")
            }
        }
    }

    func later() { state = .none }

    /// Quits, which clears the list, and opens the new version.
    func restart() {
        let wait = Process()
        wait.executableURL = URL(fileURLWithPath: "/bin/sh")
        wait.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        try? wait.run()
        NSApp.terminate(nil)
    }

    private func say(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    private struct Trouble: Error { let text: String }

    nonisolated private static func get(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        if let web = response as? HTTPURLResponse, web.statusCode != 200 { throw URLError(.badServerResponse) }
        return data
    }

    /// Unpacks the new app beside this one, makes sure it is DataLab from the same developer, and puts it in this one's place.
    nonisolated private static func swap(_ data: Data, for update: Update) async throws {
        try update.check(data)
        let files = FileManager.default, app = Bundle.main.bundleURL
        let move = Trouble(text: "DataLab can't replace itself where it is. Move it to the Applications folder, open it from there and try again.")
        guard !app.path.contains("/AppTranslocation/"), files.isWritableFile(atPath: app.deletingLastPathComponent().path),
              let folder = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true) else { throw move }
        defer { try? files.removeItem(at: folder) }

        let zip = folder.appendingPathComponent("update.zip"), out = folder.appendingPathComponent("new")
        try data.write(to: zip)
        let unpack = Process()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unpack.arguments = ["-x", "-k", zip.path, out.path]
        try unpack.run()
        unpack.waitUntilExit()

        let new = out.appendingPathComponent("DataLab.app")
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"KFA68L7WK8\" and identifier \"\(Bundle.main.bundleIdentifier ?? "")\""
        var code: SecStaticCode?, requirement: SecRequirement?
        guard unpack.terminationStatus == 0,
              SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess,
              Bundle(url: new)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == update.version
        else { throw Trouble(text: "The download isn't a signed copy of DataLab, so nothing was changed.") }
        do { _ = try files.replaceItemAt(app, withItemAt: new) } catch { throw move }
    }
}

/// One line above the play controls when there is something to say about an update.
struct UpdateBar: View {
    var body: some View {
        let updater = Updater.shared
        if updater.state != .none {
            HStack(spacing: 10) {
                switch updater.state {
                case .none: EmptyView()
                case .found(let update):
                    text("DataLab \(update.version) is out.", update.notes)
                    Button("Later") { updater.later() }.buttonStyle(LabButton())
                    Button("Update") { updater.install(update) }.buttonStyle(LabButton(primary: true))
                        .explain("Update", "Downloads the new version and puts it in place. Your list stays until you restart.")
                case .loading(let update):
                    ProgressView().controlSize(.small)
                    text("Getting DataLab \(update.version)…", "")
                case .ready(let update):
                    text("DataLab \(update.version) is installed.", "It starts the next time you open the app. Restarting now clears the list.")
                    Button("Later") { updater.later() }.buttonStyle(LabButton())
                    Button("Restart Now") { updater.restart() }.buttonStyle(LabButton(primary: true))
                        .explain("Restart Now", "Closes DataLab and opens the new version. The list is not saved, so it starts empty.")
                case .failed(let update, let why):
                    text("DataLab \(update.version) wasn't installed.", why)
                    Button("Dismiss") { updater.later() }.buttonStyle(LabButton())
                    Button("Try Again") { updater.install(update) }.buttonStyle(LabButton(primary: true))
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).background(Color.panel2)
        }
    }

    private func text(_ title: String, _ more: String) -> some View {
        HStack(spacing: 6) {
            Text(title).fontWeight(.semibold).fixedSize()
            Text(more).foregroundStyle(Color.dim).lineLimit(2).help(more)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
    }
}
