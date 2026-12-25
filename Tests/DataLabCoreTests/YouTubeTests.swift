import Foundation
import Network
import DataLabCore
import XCTest

/// A small stand-in for Google that keeps what it gets, and can drop connections or refuse.
final class FakeYouTube: @unchecked Sendable {
    struct Ask { let method: String, path: String, query: [String: String], head: [String: String], body: Data }
    private let listener: NWListener, queue = DispatchQueue(label: "fake")
    var asks: [Ask] = [], video = Data(), size = 0, thumbnail = Data()
    /// Each upload piece takes the next of these: "drop" keeps half and hangs up, "500", "401", "stuck" takes nothing, or "ok".
    var plan: [String] = [], refuse: (Int, String)?, grant = "invalid", tokens = 0
    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        let up = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { up.signal() } }
        listener.newConnectionHandler = { [unowned self] c in c.start(queue: queue); read(c, Data()) }
        listener.start(queue: queue); up.wait()
    }
    func stop() { listener.cancel() }
    func sync<T>(_ f: () -> T) -> T { queue.sync(execute: f) }

    private func read(_ c: NWConnection, _ sofar: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] d, _, done, e in
            guard let self else { return }
            var all = sofar + (d ?? Data())
            if let end = all.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                var head: [String: String] = [:]
                for l in lines.dropFirst() { let p = l.split(separator: ":", maxSplits: 1); head[p[0].lowercased()] = p[1].trimmingCharacters(in: .whitespaces) }
                let need = Int(head["content-length"] ?? "0")!, body = Data(all[end.upperBound...])
                if body.count >= need {
                    let first = lines[0].split(separator: " "), parts = URLComponents(string: String(first[1]))!
                    let ask = Ask(method: String(first[0]), path: parts.path, query: Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }, head: head, body: body)
                    asks.append(ask); answer(c, ask)
                    all = Data(); return
                }
            }
            if done || e != nil { c.cancel() } else { read(c, all) }
        }
    }
    private func reply(_ c: NWConnection, _ status: Int, _ body: String = "{}", _ head: [String: String] = [:]) {
        let text = "HTTP/1.1 \(status) X\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n" + head.map { "\($0): \($1)\r\n" }.joined() + "\r\n" + body
        c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
    }
    static func fields(_ body: Data) -> [String: String] {
        var c = URLComponents(); c.percentEncodedQuery = String(decoding: body, as: UTF8.self)
        return Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
    }
    private func progress(_ c: NWConnection) {
        if video.count == size { reply(c, 200, #"{"id":"abc123","snippet":{"channelTitle":"Test Channel"}}"#) }
        else { reply(c, 308, "", video.isEmpty ? [:] : ["Range": "bytes=0-\(video.count - 1)"]) }
    }
    private func answer(_ c: NWConnection, _ a: Ask) {
        switch a.path {
        case "/auth": reply(c, 302, "", ["Location": a.query["redirect_uri"]! + "/?state=\(a.query["state"]!)&code=thecode"])
        case "/token":
            let f = Self.fields(a.body)
            if f["grant_type"] == "refresh_token", f["refresh_token"] != "lasting" { return reply(c, 400, #"{"error":"invalid_grant"}"#) }
            tokens += 1
            reply(c, 200, #"{"access_token":"pass\#(tokens)","refresh_token":"lasting","expires_in":3600}"#)
        case "/upload/videos":
            if let refuse { return reply(c, refuse.0, #"{"error":{"message":"No.","errors":[{"reason":"\#(refuse.1)"}]}}"#) }
            size = Int(a.head["x-upload-content-length"]!)!
            reply(c, 200, "", ["Location": url.absoluteString + "/place"])
        case "/place":
            let range = a.head["content-range"]!
            if range.hasPrefix("bytes */") { return progress(c) }
            XCTAssertEqual(Int(range.dropFirst(6).prefix { $0 != "-" }), video.count, "The next piece starts where the last one ended")
            switch plan.isEmpty ? "ok" : plan.removeFirst() {
            case "drop": video += a.body.prefix(a.body.count / 2); c.cancel()
            case "500": reply(c, 503)
            case "401": reply(c, 401)
            case "404": reply(c, 404)
            case "stuck": progress(c)
            default: video += a.body; progress(c)
            }
        case "/upload/thumbnails/set":
            if let refuse { return reply(c, refuse.0, #"{"error":{"message":"No.","errors":[{"reason":"\#(refuse.1)"}]}}"#) }
            thumbnail = a.body; reply(c, 200)
        default: reply(c, 404)
        }
    }
}

final class YouTubeTests: XCTestCase {
    private var fake: FakeYouTube!, folder: URL!
    override func setUpWithError() throws {
        fake = try FakeYouTube()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { fake.stop(); try? FileManager.default.removeItem(at: folder) }

    private func key(_ signIn: String? = "lasting") throws -> YouTubeKey {
        var k = try YouTubeKey(file: Data(#"{"installed":{"client_id":"me","client_secret":"s+/=&","project_id":"my-project"}}"#.utf8))
        k.signIn = signIn; return k
    }
    private func client(_ signIn: String? = "lasting") throws -> YouTube { YouTube(try key(signIn), places: .init(standIn: fake.url), piece: 256 << 10, wait: 0.001) }
    private func film(_ bytes: Int) throws -> (URL, Data) {
        let data = Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ $0 >> 9) }), url = folder.appendingPathComponent("v.mp4")
        try data.write(to: url); return (url, data)
    }
    private func fails(_ want: YouTubeError, _ work: () async throws -> Void) async {
        do { try await work(); XCTFail("Should have failed with \(want)") } catch { XCTAssertEqual(error as? YouTubeError, want) }
    }

    func testKeyFile() throws {
        XCTAssertEqual(try key().enablePage.absoluteString, "https://console.cloud.google.com/apis/library/youtube.googleapis.com?project=my-project")
        XCTAssertThrowsError(try YouTubeKey(file: Data(#"{"web":{"client_id":"me"}}"#.utf8))) { XCTAssertEqual($0 as? YouTubeError, .wrongKind) }
        for bad in ["", "[]", "{}", #"{"installed":{"client_id":""}}"#] { XCTAssertThrowsError(try YouTubeKey(file: Data(bad.utf8))) { XCTAssertEqual($0 as? YouTubeError, .notAKey) } }
        XCTAssertEqual(try JSONDecoder().decode(YouTubeKey.self, from: JSONEncoder().encode(key())), try key())
    }

    func testSignIn() async throws {
        let lasting = try await client(nil).signIn { page in
            // Something else on the Mac calling in without the right mark is ignored.
            let back = URLComponents(url: page, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "redirect_uri" }!.value!
            URLSession.shared.dataTask(with: URL(string: back + "/?state=wrong&code=evil")!) { _, answer, _ in
                XCTAssertEqual((answer as? HTTPURLResponse)?.statusCode, 404)
                URLSession.shared.dataTask(with: page).resume()
            }.resume()
        }
        XCTAssertEqual(lasting, "lasting")
        let (page, token) = fake.sync { (fake.asks.first { $0.path == "/auth" }!, FakeYouTube.fields(fake.asks.first { $0.path == "/token" }!.body)) }
        XCTAssertEqual(page.query["scope"], "https://www.googleapis.com/auth/youtube.upload")
        XCTAssertEqual(page.query["access_type"], "offline"); XCTAssertEqual(page.query["code_challenge_method"], "S256")
        XCTAssertTrue(page.query["redirect_uri"]!.hasPrefix("http://127.0.0.1:"))
        XCTAssertEqual(token["code"], "thecode"); XCTAssertEqual(token["client_secret"], "s+/=&"); XCTAssertEqual(token["redirect_uri"], page.query["redirect_uri"])
        XCTAssertEqual(token["code_verifier"]?.count, 43)
    }

    func testSayingNoAndStopping() async throws {
        await fails(.refused) { _ = try await client(nil).signIn { page in
            let q = URLComponents(url: page, resolvingAgainstBaseURL: false)!.queryItems!, back = q.first { $0.name == "redirect_uri" }!.value!, state = q.first { $0.name == "state" }!.value!
            URLSession.shared.dataTask(with: URL(string: back + "/?error=access_denied&state=" + state)!).resume()
        } }
        let work = Task { try await client(nil).signIn { _ in } }
        try await Task.sleep(for: .milliseconds(100)); work.cancel()
        do { _ = try await work.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testUploadSurvivesDropsAndArrivesWhole() async throws {
        let (url, data) = try film(1_500_000)
        fake.plan = ["ok", "drop", "500", "401", "ok", "drop", "stuck"]
        nonisolated(unsafe) var seen: [Double] = []
        let c = try client(), made = try await c.upload(url, title: "T – é", description: "0:00 One\n3:00 Two") { seen.append($0) }
        XCTAssertEqual(made.id, "abc123"); XCTAssertEqual(made.channel, "Test Channel")
        XCTAssertEqual(made.studio.absoluteString, "https://studio.youtube.com/video/abc123/edit")
        let (video, ask) = fake.sync { (fake.video, fake.asks.first { $0.path == "/upload/videos" }!) }
        XCTAssertEqual(video, data); XCTAssertEqual(seen, seen.sorted()); XCTAssertEqual(seen.last, 1)
        XCTAssertEqual(ask.query["part"], "snippet,status"); XCTAssertEqual(ask.query["uploadType"], "resumable"); XCTAssertEqual(ask.head["authorization"], "Bearer pass1")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: ask.body) as? [String: [String: String]])
        XCTAssertEqual(sent["status"], ["privacyStatus": "private"])
        XCTAssertEqual(sent["snippet"], ["title": "T – é", "description": "0:00 One\n3:00 Two", "categoryId": "10"])

        let picture = folder.appendingPathComponent("t.jpg"); try Data([1, 2, 3]).write(to: picture)
        try await c.setThumbnail(picture, for: made)
        XCTAssertEqual(fake.sync { fake.thumbnail }, Data([1, 2, 3]))
        fake.sync { fake.refuse = (403, "forbidden") }
        await fails(.noThumbnail) { try await c.setThumbnail(picture, for: made) }
    }

    func testUploadGivesUpWithAReason() async throws {
        let (url, _) = try film(300_000)
        fake.plan = Array(repeating: "stuck", count: 50)
        await fails(.offline) { _ = try await client().upload(url, title: "", description: "") }
        fake.sync { fake.video = Data(); fake.plan = ["404"] }
        await fails(.expired) { _ = try await client().upload(url, title: "", description: "") }
        await fails(.signedOut) { _ = try await client("old").upload(url, title: "", description: "") }
        for (reason, want) in [("accessNotConfigured", YouTubeError.off), ("youtubeSignupRequired", .noChannel), ("uploadLimitExceeded", .tooMany), ("other", .other("No."))] {
            fake.sync { fake.refuse = (403, reason) }
            await fails(want) { _ = try await client().upload(url, title: "", description: "") }
        }
    }

    func testCheckingTheSignIn() async throws {
        try await client().check()
        await fails(.signedOut) { try await client("old").check() }
        await fails(.signedOut) { try await client(nil).check() }
    }

    func testWordsFitYouTube() {
        let songs = (1...3).map { SideSong(url: URL(fileURLWithPath: "/x"), title: "Song <\($0)>") }
        let r = SideResult(starts: [0, 61.9, 3700], length: 4000, tagged: true)
        let w = youTubeWords(album: "Album", artist: "Artist", songs: songs, result: r)
        XCTAssertEqual(w.title, "Artist - Album (Full Album)")
        XCTAssertEqual(w.description, "Album\nArtist\n\n0:00 Song ‹1›\n1:01 Song ‹2›\n1:01:40 Song ‹3›")
        let long = youTubeWords(album: String(repeating: "é", count: 200), artist: "A", songs: songs, result: r)
        XCTAssertEqual(long.title.count, 100); XCTAssertTrue(long.title.hasSuffix(" (Full Album)"))
        let many = (0..<400).map { SideSong(url: URL(fileURLWithPath: "/x"), title: "Sång number \($0)") }
        XCTAssertLessThanOrEqual(youTubeWords(album: "", artist: "", songs: many, result: SideResult(starts: many.indices.map { Double($0) * 60 }, length: 24000, tagged: true)).description.utf8.count, 5000)
        XCTAssertEqual(youTubeWords(album: "", artist: "", songs: [], result: SideResult(starts: [], length: 0, tagged: true)).title, "New video")
    }
}
