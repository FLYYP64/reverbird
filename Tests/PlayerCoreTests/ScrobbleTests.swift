import Foundation
import Testing
@testable import PlayerCore

final class MemorySecrets: SecretStore {
    var values: [String: String] = [:]
    subscript(key: String) -> String? { get { values[key] } set { values[key] = newValue } }
}

@Test func lastFmSignatureIsMd5OfSortedParameters() {
    // md5("api_keyKEYmethodauth.getTokenSECRET")
    #expect(Scrobbler.signature(["method": "auth.getToken", "api_key": "KEY", "format": "json"], secret: "SECRET")
            == "66ee63a18da3c919f987b342697d913c")
}

private let listen = Listen(artist: "Zespół & Spółka", title: "Tytuł = 1", album: "Płyta", duration: 200, timestamp: 1_800_000_000)

@Test func requestsCarryTheListen() throws {
    let secrets = MemorySecrets()
    secrets["listenbrainz.token"] = "T"
    let brainz = try #require(Scrobbler(secrets: secrets).request(for: listen, service: .listenbrainz))
    #expect(brainz.value(forHTTPHeaderField: "Authorization") == "Token T")
    let json = try #require(try JSONSerialization.jsonObject(with: brainz.httpBody!) as? [String: Any])
    #expect(json["listen_type"] as? String == "single")
    let payload = (json["payload"] as? [[String: Any]])?.first
    #expect(payload?["listened_at"] as? Int == 1_800_000_000)
    #expect((payload?["track_metadata"] as? [String: Any])?["artist_name"] as? String == "Zespół & Spółka")

    #expect(Scrobbler(secrets: secrets).request(for: listen, service: .lastfm) == nil)     // brak sesji
    (secrets["lastfm.key"], secrets["lastfm.secret"], secrets["lastfm.session"]) = ("K", "S", "SK")
    let fm = try #require(Scrobbler(secrets: secrets).request(for: listen, service: .lastfm))
    let body = String(decoding: fm.httpBody!, as: UTF8.self)
    #expect(body.contains("method=track.scrobble") && body.contains("sk=SK") && body.contains("api_sig="))
    #expect(body.contains("artist=Zesp%C3%B3%C5%82%20%26%20Sp%C3%B3%C5%82ka") && body.contains("track=Tytu%C5%82%20%3D%201"))
}

@MainActor @Test func failedScrobblesWaitAndGoOutLater() async throws {
    let server = try TestServer()
    server.serve("/1/submit-listens", .init(status: "503 Service Unavailable"))
    let secrets = MemorySecrets()
    secrets["listenbrainz.token"] = "T"
    let m = freshModel()
    m.scrobbler = Scrobbler(secrets: secrets, endpoints: [.listenbrainz: server.url("/1/submit-listens")])
    await m.submit(listen)
    #expect(m.library.scrobbles.count == 1)
    server.serve("/1/submit-listens", .init(body: Data(#"{"status":"ok"}"#.utf8)))
    await m.flushScrobbles()
    #expect(m.library.scrobbles.isEmpty)
    server.serve("/1/submit-listens", .init(status: "400 Bad Request"))
    await m.submit(listen)                    // odrzucony na dobre — nie ponawiamy
    #expect(m.library.scrobbles.isEmpty)
}

@MainActor @Test func shortOrNamelessTracksAreNotScrobbled() {
    var track = Track(url: URL(fileURLWithPath: "/m/a.mp3"))
    (track.artist, track.duration) = ("A", 200)
    #expect(Listen(track: track, started: Date()) != nil)
    track.duration = 20
    #expect(Listen(track: track, started: Date()) == nil)
    (track.artist, track.duration) = ("", 200)
    #expect(Listen(track: track, started: Date()) == nil)
}
