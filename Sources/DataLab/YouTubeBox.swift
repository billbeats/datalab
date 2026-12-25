import AppKit
import OrderCore
import Security
import SwiftUI
import UniformTypeIdentifiers

/// The YouTube key and sign-in, kept in the Mac's keychain. This is the only thing DataLab keeps apart from the theme and wave size.
@Observable @MainActor final class YouTubeAccount {
    static let shared = YouTubeAccount()
    private(set) var key: YouTubeKey?
    private(set) var signingIn = false
    var problem = ""
    private var task: Task<Void, Never>?
    var ready: Bool { key?.signIn != nil }

    /// A stand-in for Google, only in the test copy of the app.
    private static let standIn = Bundle.main.bundleIdentifier?.hasSuffix(".test") == true
        ? ProcessInfo.processInfo.environment["DATALAB_YOUTUBE"].flatMap(URL.init(string:)) : nil
    /// Where the test copy exports, in place of asking.
    static let testPlace = standIn == nil ? nil : ProcessInfo.processInfo.environment["DATALAB_EXPORT_TO"].map { URL(fileURLWithPath: $0) }
    private static let places = standIn.map(YouTube.Places.init(standIn:)) ?? YouTube.Places()
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: (Bundle.main.bundleIdentifier ?? "DataLab") + ".youtube", kSecAttrAccount: "YouTube"]
    }

    private init() {
        var found: CFTypeRef?
        if SecItemCopyMatching(Self.item.merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &found) == errSecSuccess, let data = found as? Data {
            key = try? JSONDecoder().decode(YouTubeKey.self, from: data)
        }
        if key == nil, Self.standIn != nil, let file = ProcessInfo.processInfo.environment["DATALAB_YOUTUBE_KEY"] { key = try? YouTubeKey(file: Data(contentsOf: URL(fileURLWithPath: file))) }
    }
    private func keep(_ new: YouTubeKey?) {
        key = new
        SecItemDelete(Self.item as CFDictionary)
        guard let new, let data = try? JSONEncoder().encode(new) else { return }
        let status = SecItemAdd(Self.item.merging([kSecValueData: data, kSecAttrLabel: "DataLab YouTube sign-in"]) { a, _ in a } as CFDictionary, nil)
        if status != errSecSuccess { problem = "The sign-in could not be kept in the keychain, so it will be asked for again next time." }
    }

    func chooseKey() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.prompt = "Use This Key"
        panel.message = "Pick the file from Google's Download JSON button. Its name starts with client_secret."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { problem = ""; keep(try YouTubeKey(file: Data(contentsOf: file))) } catch { problem = error.localizedDescription }
    }

    func signIn() {
        guard let key, !signingIn else { return }
        signingIn = true; problem = ""
        task = Task {
            do {
                let lasting = try await YouTube(key, places: Self.places).signIn { page in
                    if Self.standIn != nil { URLSession.shared.dataTask(with: page).resume() } else { Task { @MainActor in NSWorkspace.shared.open(page) } }
                }
                var new = key; new.signIn = lasting
                keep(new)
                NSApp.activate()
            } catch is CancellationError {} catch { if !Task.isCancelled { problem = Self.words(error) } }
            signingIn = false
        }
    }
    func stopSignIn() { task?.cancel() }

    /// Ends the sign-in here and with Google. The key stays, so signing in again is one click.
    func signOut() {
        guard var old = key else { return }
        let client = YouTube(old, places: Self.places)
        Task { await client.signOut() }
        old.signIn = nil; keep(old)
    }
    func forgetKey() { signOut(); keep(nil); problem = "" }

    func upload(_ job: YouTubeJob, progress: @escaping @Sendable (Double) -> Void) async throws -> (video: YouTubeVideo, thumbnail: String?) {
        guard let key else { throw YouTubeError.signedOut }
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Uploading to YouTube")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        let client = YouTube(key, places: Self.places)
        do {
            let video = try await client.upload(job.file, title: job.title, description: job.description, progress: progress)
            do { try await client.setThumbnail(job.thumbnail, for: video) } catch { return (video, Self.words(error)) }
            return (video, nil)
        } catch YouTubeError.signedOut {
            var old = key; old.signIn = nil; keep(old)
            throw YouTubeError.signedOut
        }
    }
    static func words(_ error: Error) -> String { error is URLError ? YouTubeError.offline.localizedDescription : error.localizedDescription }
}

/// What goes to YouTube once the video is made.
struct YouTubeJob: Sendable { let file: URL, thumbnail: URL, title: String, description: String }

/// The check box in the export window, with the one-time setup under it until that is done.
struct YouTubeBox: View {
    @Binding var on: Bool
    private let account = YouTubeAccount.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $on) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Upload to YouTube as Private").fontWeight(.semibold)
                    note("Only you can see it until you change that in YouTube Studio. The title, track list and thumbnail are filled in.")
                }
                .padding(.leading, 6)
            }
            .toggleStyle(.checkbox)
            if on {
                VStack(alignment: .leading, spacing: 8) {
                    if account.ready {
                        HStack { note("Signed in to YouTube."); Spacer(); Button("Sign Out") { account.signOut() }.buttonStyle(LabButton()) }
                    } else if let key = account.key {
                        step("1", "Turn on YouTube for your key", "On Google's page, press Enable. Skip this if it already says Manage.", "Open Page") { open(key.enablePage) }
                        if account.signingIn {
                            step("2", "Finish in your browser", "Pick the account that made the key, then your channel.", "Cancel") { account.stopSignIn() }
                        } else {
                            step("2", "Sign in", "Your browser opens Google's sign-in page.", "Sign In…") { account.signIn() }
                        }
                        Button("Use a Different Key") { account.forgetKey() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.dim).underline()
                    } else {
                        note("This needs a free key from Google, set up once.")
                        step("1", "Make the key", "On Google's page, pick Desktop app, press Continue, then Download JSON.", "Open Page") {
                            open(URL(string: "https://console.cloud.google.com/auth/overview/personal")!)
                        }
                        step("2", "Give it to DataLab", "It's in Downloads, and its name starts with client_secret.", "Choose File…") { account.chooseKey() }
                    }
                    if !account.problem.isEmpty { Text(account.problem).font(.system(size: 12)).foregroundStyle(Color.hot).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(.leading, 26)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
    }
    private func open(_ page: URL) { NSWorkspace.shared.open(page) }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true) }
    private func step(_ number: String, _ title: String, _ detail: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number).font(.system(size: 13, weight: .bold)).foregroundStyle(Color.accent)
            VStack(alignment: .leading, spacing: 2) { Text(title).fontWeight(.semibold); note(detail) }
            Spacer()
            Button(button, action: action).buttonStyle(LabButton())
        }
    }
}
