import AVFoundation
import Foundation
import Testing
@testable import PlayerCore

@MainActor @Test func radioKeepsPlayingAfterTheOutputDeviceChanges() async throws {
    let engine = AudioEngine()
    engine.volume = 0
    try engine.startLive(info: "radio")
    let buffer = AVAudioPCMBuffer(pcmFormat: RadioStream.format, frameCapacity: 44100 * 3)!
    buffer.frameLength = buffer.frameCapacity
    engine.enqueue(buffer) {}
    try await until { engine.position > 0.2 }
    engine.outputChanged()
    #expect(engine.isPlaying && engine.isLive)
    let before = engine.position
    try await Task.sleep(for: .seconds(0.5))
    #expect(engine.position > before)
    engine.stop()
}

@MainActor @Test func stationsWithTheSamePathStayDistinctAndRadioHasNoBookmarks() {
    let a = Track(url: URL(string: "http://a.pl/live")!), b = Track(url: URL(string: "http://b.pl/live")!)
    #expect(a.key != b.key)
    #expect(Track(url: URL(fileURLWithPath: "/m/x.mp3")).key == "/m/x.mp3")
    let m = freshModel()
    m.current = a
    m.addBookmark()
    #expect(m.library.bookmarks.isEmpty)
}

@Test func randomSmartPlaylistDoesNotReshuffleOnEveryLook() {
    let items = (0..<40).map { MediaItem(track: Track(url: URL(fileURLWithPath: "/m/\($0).mp3")), modified: Date(), added: Date()) }
    let smart = SmartPlaylist(name: "x", sort: .random)
    #expect(smart.tracks(from: items, stats: [:]) == smart.tracks(from: items, stats: [:]))
    #expect(smart.tracks(from: items, stats: [:]) != items.map(\.track))
}

@MainActor @Test func playingFreshTracksReadsTheirTags() async throws {
    let url = try makeAudio(tempDir().appendingPathComponent("plik.mp3"), ["-metadata", "title=Z tagów"])
    let m = freshModel()
    m.play([Track(url: url)], named: "Chmura", origin: "cloud:x", from: 0)
    try await until { m.playlist.tracks.first?.title == "Z tagów" }
    m.stop()
}

@MainActor @Test func twoFlushesDoNotSendTheSameListenTwice() async throws {
    let server = try TestServer()
    let secrets = MemorySecrets()
    secrets["listenbrainz.token"] = "T"
    server.serve("/1/submit-listens", .init(body: Data("{}".utf8)))
    let m = freshModel()
    m.scrobbler = Scrobbler(secrets: secrets, endpoints: [.listenbrainz: server.url("/1/submit-listens")])
    var listen = Listen(artist: "a", title: "t", album: "", duration: 100, timestamp: 1)
    listen.service = .listenbrainz
    m.library.scrobbles = [listen]
    async let first: Void = m.flushScrobbles()
    async let second: Void = m.flushScrobbles()
    _ = await (first, second)
    #expect(server.hits("/1/submit-listens") == 1 && m.library.scrobbles.isEmpty)
}
