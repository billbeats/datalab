import CryptoKit
import Foundation
import Network

/// The key Google gives for a "Desktop app", and the lasting sign-in once there is one.
public struct YouTubeKey: Codable, Equatable, Sendable {
    public let id: String, secret: String, project: String?
    public var signIn: String?

    /// Reads the file from Google's Download JSON button.
    public init(file: Data) throws {
        struct Client: Decodable { let client_id: String, client_secret: String?, project_id: String? }
        guard let kinds = try? JSONSerialization.jsonObject(with: file) as? [String: Any] else { throw YouTubeError.notAKey }
        if kinds["web"] != nil { throw YouTubeError.wrongKind }
        guard let made = try? JSONDecoder().decode([String: Client].self, from: file)["installed"], !made.client_id.isEmpty else { throw YouTubeError.notAKey }
        (id, secret, project) = (made.client_id, made.client_secret ?? "", made.project_id)
    }
    /// Where YouTube is turned on for the key's own project.
    public var enablePage: URL {
        var page = URLComponents(string: "https://console.cloud.google.com/apis/library/youtube.googleapis.com")!
        if let project { page.queryItems = [URLQueryItem(name: "project", value: project)] }
        return page.url!
    }
}

public enum YouTubeError: LocalizedError, Equatable {
    case notAKey, wrongKind, refused, signedOut, off, noChannel, tooMany, noThumbnail, expired, offline, timedOut, other(String)
    public var errorDescription: String? {
        switch self {
        case .notAKey: "That isn't the key file from Google. It is the one from the Download JSON button."
        case .wrongKind: "That key is for a website. Make a new one in Google and pick Desktop app."
        case .refused: "Google says the sign-in was not allowed. Add your Google email under Test users on Google's Audience page, then try again and press Continue when it asks."
        case .signedOut: "The YouTube sign-in has run out. Sign in again."
        case .off: "YouTube Data API v3 is not turned on for this Google project. Turn it on, wait a minute, then try again."
        case .noChannel: "This Google account has no YouTube channel yet. Make one on YouTube, then try again."
        case .tooMany: "YouTube won't take more uploads today. Try again tomorrow."
        case .noThumbnail: "YouTube didn't take the thumbnail. Custom thumbnails need a channel verified by phone. You can add Thumbnail.jpg in YouTube Studio."
        case .expired: "YouTube dropped the unfinished upload. Start it again."
        case .offline: "The connection to YouTube was lost. The video is still in the folder, so you can try the upload again."
        case .timedOut: "The sign-in wasn't finished in the browser. Try again."
        case .other(let text): "YouTube said: \(text)"
        }
    }
}

public struct YouTubeVideo: Equatable, Sendable {
    public let id: String, channel: String
    public var studio: URL { URL(string: "https://studio.youtube.com/video/\(id)/edit")! }
}

/// The words YouTube gets with a video. It allows 100 characters of title and 5,000 bytes of description, without < or >.
public func youTubeWords(album: String, artist: String, songs: [SideSong], result: SideResult) -> (title: String, description: String) {
    func clean(_ s: String) -> String { s.replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›") }
    let kind = recordKind(songs: songs.count, length: result.length), tail = kind.isEmpty ? "" : " (\(kind))"
    let name = [artist, album.isEmpty && songs.count == 1 ? songs[0].title : album].filter { !$0.isEmpty }.joined(separator: " - ")
    let title = clean(name.isEmpty ? "New video" : String(name.prefix(100 - tail.count)) + tail)
    var lines = [album, artist].filter { !$0.isEmpty }
    if songs.count > 1 { lines += (lines.isEmpty ? [] : [""]) + chapterLines(songs, result) }
    var text = ""
    for l in lines.map(clean) { if text.utf8.count + l.utf8.count + 1 > 5000 { break }; text += (text.isEmpty ? "" : "\n") + l }
    return (title, text)
}

public struct YouTube: Sendable {
    /// Google's addresses. A stand-in is used in tests.
    public struct Places: Sendable {
        public var signIn = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!, token = URL(string: "https://oauth2.googleapis.com/token")!
        public var revoke = URL(string: "https://oauth2.googleapis.com/revoke")!, upload = URL(string: "https://www.googleapis.com/upload/youtube/v3/")!
        public init() {}
        public init(standIn: URL) {
            signIn = standIn.appendingPathComponent("auth"); token = standIn.appendingPathComponent("token")
            revoke = standIn.appendingPathComponent("revoke"); upload = standIn.appendingPathComponent("upload/")
        }
    }
    /// Only allows uploading and managing what was uploaded, not reading the account.
    private static let scope = "https://www.googleapis.com/auth/youtube.upload"
    private let key: YouTubeKey, places: Places, piece: Int, wait: Double
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60; c.timeoutIntervalForResource = 3600; c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()

    /// `piece` is how much goes up at a time, in steps of 256 KB. `wait` is the first pause after a lost connection, in seconds.
    public init(_ key: YouTubeKey, places: Places = Places(), piece: Int = 16 << 20, wait: Double = 1) { self.key = key; self.places = places; self.piece = piece; self.wait = wait }

    // MARK: Signing in

    /// Opens Google in the browser and waits for the answer. Returns the lasting sign-in.
    public func signIn(open: @Sendable (URL) -> Void) async throws -> String {
        func random() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).web }
        let state = random(), proof = random()
        let answer = try BrowserAnswer(state: state)
        defer { answer.stop() }
        let back = "http://127.0.0.1:\(try await answer.port())"
        var page = URLComponents(url: places.signIn, resolvingAgainstBaseURL: false)!
        page.queryItems = ["client_id": key.id, "redirect_uri": back, "response_type": "code", "scope": Self.scope, "state": state, "access_type": "offline", "prompt": "consent",
                           "code_challenge": Data(SHA256.hash(data: Data(proof.utf8))).web, "code_challenge_method": "S256"].map(URLQueryItem.init)
        open(page.url!)
        let code = try await answer.code()
        let got = try await token(["code": code, "code_verifier": proof, "redirect_uri": back, "grant_type": "authorization_code"])
        guard let lasting = got.refresh_token else { throw YouTubeError.refused }
        return lasting
    }

    /// Asks Google whether the sign-in still works. Throws `signedOut` when it doesn't.
    public func check() async throws {
        guard let lasting = key.signIn else { throw YouTubeError.signedOut }
        _ = try await pass.get { try await token(["refresh_token": lasting, "grant_type": "refresh_token"]) }
    }

    /// Ends the sign-in with Google too.
    public func signOut() async { if let old = key.signIn { _ = try? await session.data(for: form(places.revoke, ["token": old])) } }

    private struct Token: Decodable, Sendable { let access_token: String, refresh_token: String?, expires_in: Double? }
    private func token(_ fields: [String: String]) async throws -> Token {
        let (data, answer) = try await session.data(for: form(places.token, fields.merging(["client_id": key.id, "client_secret": key.secret]) { a, _ in a }))
        let status = (answer as! HTTPURLResponse).statusCode
        guard status == 200 else {
            let why = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            if status >= 500 { throw URLError(.badServerResponse) }
            throw why == "invalid_grant" ? (fields["code"] == nil ? YouTubeError.signedOut : .refused) : YouTubeError.other(why ?? "error \(status)")
        }
        return try JSONDecoder().decode(Token.self, from: data)
    }
    private func form(_ url: URL, _ fields: [String: String]) -> URLRequest {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var r = URLRequest(url: url); r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&").utf8)
        return r
    }

    /// The short pass each request carries, made new shortly before it runs out.
    private actor Pass {
        private var now: (text: String, until: Date)?
        func get(_ make: () async throws -> Token) async throws -> String {
            if let now, now.until.timeIntervalSinceNow > 120 { return now.text }
            let made = try await make()
            now = (made.access_token, Date(timeIntervalSinceNow: made.expires_in ?? 3000))
            return made.access_token
        }
        func drop() { now = nil }
    }
    private let pass = Pass()
    private func signed(_ r: URLRequest) async throws -> URLRequest {
        guard let lasting = key.signIn else { throw YouTubeError.signedOut }
        var r = r
        r.setValue("Bearer " + (try await pass.get { try await token(["refresh_token": lasting, "grant_type": "refresh_token"]) }), forHTTPHeaderField: "Authorization")
        return r
    }

    // MARK: Uploading

    /// Uploads a video that only its owner can see. A lost connection picks up where it stopped.
    public func upload(_ file: URL, title: String, description: String, progress: @Sendable (Double) -> Void = { _ in }) async throws -> YouTubeVideo {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = Int(try handle.seekToEnd())
        guard size > 0 else { throw CocoaError(.fileReadCorruptFile) }
        var ask = URLRequest(url: URL(string: "videos?uploadType=resumable&part=snippet,status", relativeTo: places.upload)!.absoluteURL)
        ask.httpMethod = "POST"
        ask.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        ask.setValue(String(size), forHTTPHeaderField: "X-Upload-Content-Length"); ask.setValue("video/mp4", forHTTPHeaderField: "X-Upload-Content-Type")
        // Category 10 is Music. YouTube makes a video public when it isn't told, so private is always sent.
        ask.httpBody = try JSONSerialization.data(withJSONObject: ["snippet": ["title": title, "description": description, "categoryId": "10"], "status": ["privacyStatus": "private"]])
        let (_, started) = try await keepTrying { try await send(ask) }
        guard let place = started.value(forHTTPHeaderField: "Location").flatMap(URL.init(string:)) else { throw YouTubeError.other("no place to upload to") }

        var sent = 0, tries = 0, unsure = false
        while true {
            try Task.checkCancellation()
            do {
                var r = URLRequest(url: place), body = Data()
                r.httpMethod = "PUT"
                if unsure {
                    // Ask how much arrived.
                    r.setValue("bytes */\(size)", forHTTPHeaderField: "Content-Range")
                } else {
                    try handle.seek(toOffset: UInt64(sent))
                    body = try handle.read(upToCount: min(piece, size - sent)) ?? Data()
                    guard !body.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                    r.setValue("bytes \(sent)-\(sent + body.count - 1)/\(size)", forHTTPHeaderField: "Content-Range")
                    r.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
                }
                let (data, answer) = try await send(r, body: body, uploading: true)
                if answer.statusCode == 308 {
                    // "bytes=0-999" means 1,000 have arrived. No range means none have.
                    let arrived = answer.value(forHTTPHeaderField: "Range").flatMap { $0.split(separator: "-").last }.flatMap { Int($0) }.map { $0 + 1 } ?? 0
                    guard arrived <= size else { throw YouTubeError.expired }
                    // Only real headway clears the count of tries, so this can't go round forever.
                    let stuck = !unsure && arrived <= sent
                    if arrived > sent { tries = 0 }
                    (sent, unsure) = (arrived, false)
                    if stuck { throw URLError(.networkConnectionLost) }
                    progress(Double(sent) / Double(size))
                    continue
                }
                struct Made: Decodable { struct Snippet: Decodable { let channelTitle: String? }; let id: String, snippet: Snippet? }
                let made = try JSONDecoder().decode(Made.self, from: data)
                progress(1)
                return YouTubeVideo(id: made.id, channel: made.snippet?.channelTitle ?? "")
            } catch let error as URLError where error.code != .cancelled {
                tries += 1; unsure = true
                guard tries <= 10 else { throw YouTubeError.offline }
                try await Task.sleep(for: .seconds(wait * min(60, pow(2, Double(tries - 1)))))
            }
        }
    }

    public func setThumbnail(_ picture: URL, for video: YouTubeVideo) async throws {
        var parts = URLComponents(url: URL(string: "thumbnails/set", relativeTo: places.upload)!.absoluteURL, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "uploadType", value: "media"), URLQueryItem(name: "videoId", value: video.id)]
        var r = URLRequest(url: parts.url!)
        r.httpMethod = "POST"; r.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        let ask = r, body = try Data(contentsOf: picture)
        do { _ = try await keepTrying { try await send(ask, body: body) } } catch let error as YouTubeError where error != .signedOut && error != .offline { throw YouTubeError.noThumbnail }
    }

    private func keepTrying<T: Sendable>(_ work: () async throws -> T) async throws -> T {
        for turn in 0... {
            do { return try await work() } catch let error as URLError where error.code != .cancelled {
                guard turn < 4 else { throw YouTubeError.offline }
                try await Task.sleep(for: .seconds(wait * pow(2, Double(turn))))
            }
        }
        throw YouTubeError.offline
    }

    /// Sends with the sign-in, and turns YouTube's refusals into something to act on. Its own hiccups count as a lost connection.
    private func send(_ r: URLRequest, body: Data? = nil, uploading: Bool = false) async throws -> (Data, HTTPURLResponse) {
        for turn in 0...1 {
            let ready = try await signed(r)
            let (data, answer) = body == nil ? try await session.data(for: ready) : try await session.upload(for: ready, from: body!)
            let answered = answer as! HTTPURLResponse, status = answered.statusCode
            if (200..<300).contains(status) || (uploading && status == 308) { return (data, answered) }
            if status == 401, turn == 0 { await pass.drop(); continue }
            if status == 401 { throw YouTubeError.signedOut }
            if status >= 500 || status == 408 || status == 429 { throw URLError(.badServerResponse) }
            if uploading, status == 404 || status == 410 { throw YouTubeError.expired }
            let problem = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
            let why = ((problem?["errors"] as? [[String: Any]])?.first?["reason"] as? String) ?? ""
            switch why {
            case "accessNotConfigured", "SERVICE_DISABLED": throw YouTubeError.off
            case "youtubeSignupRequired": throw YouTubeError.noChannel
            case "uploadLimitExceeded", "quotaExceeded", "dailyLimitExceeded", "rateLimitExceeded": throw YouTubeError.tooMany
            default: throw YouTubeError.other(problem?["message"] as? String ?? "error \(status)")
            }
        }
        throw YouTubeError.signedOut
    }
}

private extension Data {
    var web: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}

/// Listens on this Mac only, for the browser coming back from Google with the answer.
private final class BrowserAnswer: @unchecked Sendable {
    private let listener: NWListener, state: String, queue = DispatchQueue(label: "youtube.answer")
    private let ports: AsyncThrowingStream<UInt16, Error>, answers: AsyncThrowingStream<String, Error>, finish: AsyncThrowingStream<String, Error>.Continuation

    init(state: String) throws {
        self.state = state
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: how)
        let (ports, port) = AsyncThrowingStream<UInt16, Error>.makeStream(); self.ports = ports
        (answers, finish) = AsyncThrowingStream<String, Error>.makeStream()
        listener.stateUpdateHandler = { [listener] in
            switch $0 {
            case .ready: port.yield(listener.port!.rawValue); port.finish()
            case .failed(let error): port.finish(throwing: error)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] c in guard let self else { return c.cancel() }; c.start(queue: queue); read(c, Data()) }
        listener.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 600) { [finish] in finish.finish(throwing: YouTubeError.timedOut) }
    }
    func stop() { listener.cancel(); finish.finish() }
    func port() async throws -> UInt16 { for try await p in ports { return p }; throw CancellationError() }
    func code() async throws -> String { for try await c in answers { return c }; try Task.checkCancellation(); throw YouTubeError.timedOut }

    private func read(_ c: NWConnection, _ sofar: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let all = sofar + (data ?? Data())
            if all.range(of: Data("\r\n\r\n".utf8)) != nil { answer(c, String(decoding: all, as: UTF8.self)) }
            else if done || error != nil || all.count > 32768 { c.cancel() } else { read(c, all) }
        }
    }
    private func answer(_ c: NWConnection, _ request: String) {
        let words = request.prefix { !$0.isNewline }.split(separator: " ")
        let items = words.count > 1 && words[0] == "GET" ? URLComponents(string: String(words[1]))?.queryItems ?? [] : []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        // Anything without this sign-in's own mark is not the answer.
        let real = item("state") == state, code = item("code")
        let text = !real ? "Not found" : code != nil ? "DataLab is signed in. You can close this page." : "DataLab was not signed in. You can close this page and try again."
        let page = "<!doctype html><meta charset=utf-8><title>DataLab</title><body style=\"font:20px -apple-system;background:#161616;color:#eee;display:grid;place-items:center;height:90vh\"><p>\(text)"
        let head = "HTTP/1.1 \(real ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data((head + page).utf8), completion: .contentProcessed { [finish] _ in
            c.cancel()
            guard real else { return }
            if let code { finish.yield(code); finish.finish() } else { finish.finish(throwing: YouTubeError.refused) }
        })
    }
}
