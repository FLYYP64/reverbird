import Foundation
import Testing
@testable import PlayerCore

@MainActor @Test func scanReadsTagsAndSurvivesRestart() async throws {
    let music = tempDir(), state = tempDir().appendingPathComponent("media.json")
    try makeAudio(music.appendingPathComponent("a.flac"), ["-metadata", "title=Alfa", "-metadata", "artist=Żuk",
        "-metadata", "album=Łąka", "-metadata", "genre=Jazz", "-metadata", "date=1999"])
    try makeAudio(music.appendingPathComponent("b.mp3"), ["-metadata", "title=Beta"])
    let lib = MediaLibrary(file: state)
    await lib.scan([music])
    let a = try #require(lib.items.first { $0.track.title == "Alfa" }).track
    #expect(a.artist == "Żuk" && a.album == "Łąka" && a.genre == "Jazz" && a.year == "1999" && a.duration > 1.9)
    #expect(lib.items.count == 2)
    #expect(MediaLibrary(file: state).items == lib.items)
}

@MainActor @Test func rescanForgetsDeletedFilesButKeepsAnUnavailableFolder() async throws {
    let music = tempDir(), disk = tempDir(), lib = MediaLibrary(file: tempDir().appendingPathComponent("media.json"))
    let gone = try makeAudio(music.appendingPathComponent("gone.wav"), seconds: 1)
    try makeAudio(music.appendingPathComponent("stays.wav"), seconds: 1)
    try makeAudio(disk.appendingPathComponent("external.wav"), seconds: 1)
    await lib.scan([music, disk])
    let added = try #require(lib.items.first { $0.track.title == "stays" }).added
    try FileManager.default.removeItem(at: gone)
    try FileManager.default.removeItem(at: disk)          // „odłączony dysk”
    await lib.scan([music, disk])
    #expect(Set(lib.items.map(\.track.title)) == ["stays", "external"])
    #expect(lib.items.first { $0.track.title == "stays" }?.added == added)
    await lib.scan([music])                               // folder usunięty z biblioteki
    #expect(lib.items.map(\.track.title) == ["stays"])
}

private func item(_ title: String, artist: String = "", genre: String = "", year: String = "", duration: Double = 100,
                  daysAgo: Double = 100) -> MediaItem {
    var t = Track(url: URL(fileURLWithPath: "/m/\(title).mp3"))
    (t.artist, t.genre, t.year, t.duration) = (artist, genre, year, duration)
    return MediaItem(track: t, modified: .distantPast, added: Date(timeIntervalSinceNow: -daysAgo * 86400))
}

@Test func smartPlaylistAppliesRulesSortAndLimit() {
    let items = [item("Cztery", artist: "Żółw", genre: "Rock", year: "1980", daysAgo: 2),
                 item("Jeden", artist: "Adam", genre: "Jazz", year: "1995"),
                 item("Dwa", artist: "Zenon", genre: "Rock", year: "2005"),
                 item("Trzy", artist: "Bela", genre: "Pop", year: "2010", duration: 400)]
    var played = TrackStats()
    played.rating = 5; played.playCount = 3; played.lastPlayed = Date()
    let stats = ["/m/Dwa.mp3": played]
    func titles(_ rules: [Rule], all: Bool = true, sort: SmartSort = .title, limit: Int = 0) -> [String] {
        SmartPlaylist(name: "x", rules: rules, matchAll: all, sort: sort, limit: limit)
            .tracks(from: items, stats: stats).map(\.title)
    }
    #expect(titles([]) == ["Cztery", "Dwa", "Jeden", "Trzy"])
    #expect(titles([Rule(.genre, .contains, "rock")]) == ["Cztery", "Dwa"])
    #expect(titles([Rule(.artist, .contains, "zolw")]) == ["Cztery"])
    #expect(titles([Rule(.genre, .notContains, "rock")]) == ["Jeden", "Trzy"])
    #expect(titles([Rule(.genre, .equals, "JAZZ")]) == ["Jeden"])
    #expect(titles([Rule(.genre, .contains, "rock"), Rule(.year, .atLeast, "2000")]) == ["Dwa"])
    #expect(titles([Rule(.genre, .equals, "jazz"), Rule(.duration, .atLeast, "300")], all: false) == ["Jeden", "Trzy"])
    #expect(titles([Rule(.rating, .atLeast, "4")]) == ["Dwa"])
    #expect(titles([Rule(.playCount, .atMost, "0")]) == ["Cztery", "Jeden", "Trzy"])
    #expect(titles([Rule(.addedDays, .atMost, "7")]) == ["Cztery"])
    #expect(titles([Rule(.playedDays, .atLeast, "1")]) == ["Cztery", "Jeden", "Trzy"])   // nigdy też się liczy
    #expect(titles([Rule(.year, .atLeast, ""), Rule(.rating, .atLeast, "abc")]) == ["Cztery", "Dwa", "Jeden", "Trzy"])
    #expect(titles([], sort: .artist, limit: 2) == ["Jeden", "Trzy"])
    #expect(titles([], sort: .playCount, limit: 1) == ["Dwa"])
    #expect(titles([], sort: .added, limit: 1) == ["Cztery"])
}

@Test func savedSmartPlaylistsComeBack() throws {
    let file = tempDir().appendingPathComponent("library.json")
    var lib = Library.load(from: file)
    #expect(lib.smart.map(\.name).contains("Najlepiej oceniane"))
    lib.smart = [SmartPlaylist(name: "Moje", rules: [Rule(.genre, .contains, "x")], matchAll: false, sort: .random, limit: 5)]
    lib.folders = [URL(fileURLWithPath: "/m", isDirectory: true)]
    try lib.save(to: file)
    let again = Library.load(from: file)
    #expect(again.smart == lib.smart && again.folders == lib.folders)
}

@MainActor @Test func playingFromTheLibraryReusesItsPlaylist() throws {
    let m = freshModel()
    let tracks = try [toneFile(3), toneFile(3)].map { Track(url: $0) }
    m.play(tracks, named: "Biblioteka", origin: "library", from: 1)
    #expect(m.library.playlists.count == 2 && m.playlist.name == "Biblioteka" && m.current?.url == tracks[1].url)
    m.play([tracks[0]], named: "Biblioteka", origin: "library", from: 0)
    #expect(m.library.playlists.count == 2 && m.playlist.tracks.count == 1 && m.current?.url == tracks[0].url)
    m.stop()
}
