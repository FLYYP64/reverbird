import Foundation
import Network
import Testing
@testable import PlayerCore

/// Mały serwer HTTP na potrzeby testów: oddaje przygotowane odpowiedzi z pamięci.
final class TestServer: @unchecked Sendable {
    struct Reply { var headers: [String] = []; var body = Data(); var status = "200 OK"; var keepOpen = false }
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test-server")
    private var connections: [NWConnection] = []
    private var replies: [String: Reply] = [:]
    private(set) var port: UInt16 = 0
    private var counts: [String: Int] = [:]
    func hits(_ path: String) -> Int { queue.sync { counts[path] ?? 0 } }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.connections.append(connection)
            connection.start(queue: self.queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let path = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                self.counts[path, default: 0] += 1
                let reply = self.replies[path] ?? Reply(status: "404 Not Found")
                var head = ["HTTP/1.0 \(reply.status)"] + reply.headers
                if !reply.keepOpen { head.append("Content-Length: \(reply.body.count)") }
                let response = Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8) + reply.body
                connection.send(content: response, completion: .contentProcessed { _ in
                    if !reply.keepOpen { connection.cancel() }
                })
            }
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }

    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }
    func serve(_ path: String, _ reply: Reply) { queue.sync { replies[path] = reply } }
    deinit { listener.cancel(); connections.forEach { $0.cancel() } }
}

/// Dane stacji z tytułami wplecionymi co `interval` bajtów (protokół ICY).
private func icy(_ audio: Data, interval: Int, titles: [String]) -> Data {
    var out = Data(), offset = 0, index = 0
    while offset < audio.count {
        let chunk = audio[offset..<min(offset + interval, audio.count)]
        out += chunk
        offset += chunk.count
        guard chunk.count == interval else { break }
        if index < titles.count {
            var meta = Data("StreamTitle='\(titles[index])';".utf8)
            meta += Data(repeating: 0, count: (16 - meta.count % 16) % 16)
            out.append(UInt8(meta.count / 16))
            out += meta
        } else {
            out.append(0)
        }
        index += 1
    }
    return out
}

@Test func icyTitlesAreCutOutOfTheAudioInAnyChunking() {
    let audio = Data((0..<1000).map { UInt8($0 % 251) })
    let wire = icy(audio, interval: 100, titles: ["Żółta – Łódź", "Drugi 'cytat'"])
    for step in [1, 7, 64, wire.count] {
        var parser = IcyParser(interval: 100)
        var got = Data(), titles: [String] = []
        for start in stride(from: 0, to: wire.count, by: step) {
            let part = parser.feed(wire.subdata(in: start..<min(start + step, wire.count)))
            got += part.audio
            titles += part.titles
        }
        #expect(got == audio && titles == ["Żółta – Łódź", "Drugi 'cytat'"])
    }
}

@Test func oggHeaderPagesAreKeptForRecording() throws {
    let url = try makeAudio(tempDir().appendingPathComponent("a.ogg"), seconds: 3, ["-c:a", "libopus"])
    let data = try Data(contentsOf: url)
    let headers = try #require(oggHeaders(data.prefix(20000)))
    #expect(headers.count > 0 && headers.count < 2000 && data.starts(with: headers))
}

@MainActor @Test func radioPlaysShowsTitlesAndRecords() async throws {
    let server = try TestServer()
    let mp3 = try Data(contentsOf: makeAudio(tempDir().appendingPathComponent("s.mp3"), seconds: 20,
                                              ["-b:a", "128k", "-write_xing", "0", "-id3v2_version", "0"]))
    server.serve("/live", .init(headers: ["Content-Type: audio/mpeg", "icy-metaint: 8192", "icy-name: Testowe", "icy-br: 128"],
                                body: icy(mp3, interval: 8192, titles: ["Ktoś - Coś"]), keepOpen: true))
    let m = freshModel()
    m.recordingsFolder = tempDir()
    m.addStation(name: "Moje radio", url: server.url("/live"))
    m.playStation(m.library.stations.last!)
    try await until { m.isPlaying && m.current?.artist == "Moje radio" && m.current?.title == "Ktoś - Coś" }
    #expect(m.info.contains("128 kb/s") && m.duration == 0)
    try await until { m.meters.position > 0.5 }
    m.toggleRecording()
    #expect(m.isRecording)
    m.stop()
    #expect(!m.isPlaying && !m.isRecording)
}

@MainActor @Test func recordingIsAPlayableCopyOfTheStream() async throws {
    let server = try TestServer()
    let mp3 = try Data(contentsOf: makeAudio(tempDir().appendingPathComponent("s.mp3"), seconds: 8))
    server.serve("/live", .init(headers: ["Content-Type: audio/mpeg"], body: mp3, keepOpen: true))
    let m = freshModel()
    m.recordingsFolder = tempDir()
    m.addStation(name: "Nagrywane: 1/2", url: server.url("/live"))
    m.recordNextStream = true
    m.playStation(m.library.stations.last!)
    try await until { m.isPlaying && m.meters.position > 0.3 }
    m.stop()
    let files = try FileManager.default.contentsOfDirectory(at: m.recordingsFolder, includingPropertiesForKeys: nil)
    #expect(files.count == 1 && files[0].pathExtension == "mp3")
    #expect(await Metadata.read(files[0]).duration > 5)
}

@MainActor @Test func deadStationSaysSoAndPlaylistOfStationsResolves() async throws {
    let server = try TestServer()
    let mp3 = try Data(contentsOf: makeAudio(tempDir().appendingPathComponent("s.mp3"), seconds: 8))
    server.serve("/live", .init(headers: ["Content-Type: audio/mpeg"], body: mp3, keepOpen: true))
    server.serve("/list.pls", .init(headers: ["Content-Type: audio/x-scpls"],
                                    body: Data("[playlist]\nFile1=\(server.url("/live").absoluteString)\n".utf8)))
    let m = freshModel()
    m.addStation(name: "Nie ma", url: server.url("/brak"))
    m.addStation(name: "Z listy", url: server.url("/list.pls"))
    m.playStation(m.library.stations[m.library.stations.count - 2])
    try await until { m.message?.contains("Nie ma") == true && !m.isPlaying }
    m.next()
    try await until { m.isPlaying && m.meters.position > 0.2 }
    #expect(m.current?.artist == "Z listy")
    m.togglePlay()
    #expect(!m.isPlaying)
    m.togglePlay()
    try await until { m.isPlaying }
    m.stop()
}

@Test func addressWithoutSchemeOrWithBadOneIsHandled() {
    #expect(Station.address("radio.example.com:8000/x")?.absoluteString == "http://radio.example.com:8000/x")
    #expect(Station.address(" https://a.pl/s ")?.absoluteString == "https://a.pl/s")
    #expect(Station.address("file:///etc/passwd") == nil && Station.address("to nie adres") == nil && Station.address("") == nil)
}

@Test func directoryResultsKeepOnlyPlayableStations() throws {
    let json = Data(#"[{"name":" Jazz FM ","url_resolved":"http://a.pl/s","codec":"MP3","bitrate":128,"countrycode":"PL"},{"name":"Zła","url_resolved":"file:///etc/passwd"},{"name":"","url_resolved":"http://b.pl/s"}]"#.utf8)
    let found = RadioDirectory.parse(json)
    #expect(found.map(\.name) == ["Jazz FM"] && found[0].detail == "PL · MP3 · 128 kb/s")
}
