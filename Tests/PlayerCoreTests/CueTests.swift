import AVFoundation
import Testing
@testable import PlayerCore

func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("odt-" + UUID().uuidString)
    try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d.resolvingSymlinksInPath()
}

/// Plik z sinusem zrobiony przez FFmpeg, z dowolnymi dodatkowymi argumentami (kodek, tagi).
@discardableResult
func makeAudio(_ url: URL, seconds: Double = 2, _ extra: [String] = []) throws -> URL {
    let p = Process()
    p.executableURL = Tools.find("ffmpeg")!
    p.arguments = ["-v", "error", "-y", "-f", "lavfi", "-i", "sine=frequency=440:duration=\(seconds)", "-ac", "2"] + extra + [url.path]
    try p.run()
    p.waitUntilExit()
    #expect(p.terminationStatus == 0)
    return url
}

@MainActor @discardableResult
func until(_ timeout: Double = 10, _ condition: () -> Bool) async throws -> Double {
    let began = Date()
    while !condition() && -began.timeIntervalSinceNow < timeout { try await Task.sleep(for: .milliseconds(30)) }
    #expect(condition())
    return -began.timeIntervalSinceNow
}

@MainActor func freshModel(_ dir: URL = tempDir()) -> PlayerModel {
    let m = PlayerModel(stateFile: dir.appendingPathComponent("library.json"))
    m.setVolume(0)
    // Testy nie mogą sięgać do pęku kluczy ani do folderu Muzyka użytkownika.
    m.scrobbler = Scrobbler(secrets: MemorySecrets())
    (m.recordingsFolder, m.podcastsFolder, m.cloudFolder) = (dir.appendingPathComponent("r"), dir.appendingPathComponent("p"), dir.appendingPathComponent("c"))
    m.youTubeFolder = dir.appendingPathComponent("y")
    return m
}

private let cue = """
REM GENRE Rock
REM DATE 1998
PERFORMER "Zespół"
TITLE "Płyta"
FILE "album.wav" WAVE
  TRACK 01 AUDIO
    TITLE "Pierwszy"
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    TITLE "Drugi"
    PERFORMER "Gość"
    INDEX 00 00:01:00
    INDEX 01 00:01:15
  TRACK 03 AUDIO
    INDEX 01 00:02:30
"""

private func album(_ encoding: String.Encoding = .utf8, ext: String = "wav") throws -> (dir: URL, cue: URL, audio: URL) {
    let dir = tempDir()
    let audio = try makeAudio(dir.appendingPathComponent("album.\(ext)"), seconds: 3.8)
    let sheet = dir.appendingPathComponent("album.cue")
    try cue.data(using: encoding)!.write(to: sheet)
    return (dir, sheet, audio)
}

@Test(arguments: [String.Encoding.utf8, .windowsCP1250, .utf16])
func cueSheetGivesTitlesAndTimes(encoding: String.Encoding) throws {
    let a = try album(encoding)
    let t = CueSheet.tracks(in: a.cue)
    #expect(t.map(\.title) == ["Pierwszy", "Drugi", "Ścieżka 3"])
    #expect(t.map(\.artist) == ["Zespół", "Gość", "Zespół"])
    #expect(t.allSatisfy { $0.album == "Płyta" && $0.genre == "Rock" && $0.year == "1998" && $0.url == a.audio })
    #expect(t.map(\.start) == [0, 1.2, 2.4])      // 75 ramek na sekundę
    #expect(t.map(\.end) == [1.2, 2.4, nil])
    #expect(abs(t[1].duration - 1.2) < 0.001)
    #expect(Set(t.map(\.key)).count == 3)
}

@Test func cueFindsAudioWithAnotherExtensionAndIgnoresMissingFiles() throws {
    let a = try album(ext: "flac")
    #expect(CueSheet.tracks(in: a.cue).first?.url == a.audio)
    try FileManager.default.removeItem(at: a.audio)
    #expect(CueSheet.tracks(in: a.cue).isEmpty)
    try Data("śmieci\nFILE\nINDEX 01 xx".utf8).write(to: a.cue)
    #expect(CueSheet.tracks(in: a.cue).isEmpty)
}

@Test func folderWithCueListsItsTracksInsteadOfTheBigFile() throws {
    let a = try album()
    let other = try makeAudio(a.dir.appendingPathComponent("bonus.wav"), seconds: 1)
    let t = AudioFiles.tracks([a.dir])
    #expect(t.map(\.title) == ["Pierwszy", "Drugi", "Ścieżka 3", "bonus"])
    #expect(AudioFiles.tracks([a.cue]).count == 3)
    #expect(AudioFiles.tracks([other]).map(\.url) == [other])
}

@Test func stateFromThePreviousVersionKeepsItsTracks() throws {
    let file = tempDir().appendingPathComponent("library.json")
    try Data(#"{"playlists":[{"id":"00000000-0000-0000-0000-000000000001","name":"Stara","tracks":[{"id":"00000000-0000-0000-0000-000000000002","url":"file:///m/a.mp3","title":"A","artist":"B","duration":12}]}],"selected":0,"volume":0.4,"settings":{"skin":"neon","crossfadeSeconds":3},"effects":{"reverb":0.5}}"#.utf8).write(to: file)
    let lib = Library.load(from: file)
    #expect(lib.playlists[0].tracks.first?.title == "A" && lib.playlists[0].tracks.first?.album == "")
    #expect(lib.settings.skin == "neon" && lib.effects.reverb == 0.5 && lib.stats.isEmpty && lib.folders.isEmpty)
}

@MainActor @Test func engineSegmentIsMeasuredFromItsOwnStart() async throws {
    let engine = AudioEngine()
    engine.volume = 0
    var finished = 0
    engine.onFinish = { finished += 1 }
    try engine.load(try toneFile(5), segment: Segment(start: 2, end: 3))
    #expect(engine.duration == 1 && engine.position == 0)
    try engine.play()
    let took = try await until { finished == 1 }
    #expect(took < 1.6)
    try engine.load(try toneFile(5), segment: Segment(start: 2, end: 4))
    engine.seek(to: 1.5)
    #expect(abs(engine.position - 1.5) < 0.01)
}

@MainActor @Test func engineContinuesIntoTheNextSegmentWithoutStopping() async throws {
    let engine = AudioEngine()
    engine.volume = 0
    var continued = 0, finished = 0
    engine.onContinue = { continued += 1 }
    engine.onFinish = { finished += 1 }
    try engine.load(try toneFile(3), segment: Segment(start: 0, end: 1))
    try engine.play()
    #expect(engine.extend(to: 2.5))
    try await until { continued == 1 }
    let seen = "finished \(finished) playing \(engine.isPlaying) duration \(engine.duration) position \(engine.position)"
    #expect(finished == 0 && engine.isPlaying && engine.duration == 1.5 && engine.position < 0.5, "\(seen)")
    try await until { finished == 1 }
    #expect(continued == 1)
}

@MainActor @Test func modelPlaysACueAlbumStraightThrough() async throws {
    let a = try album()
    let m = freshModel()
    m.library.settings.crossfadeSeconds = 2      // ciągłej płyty nie miksujemy
    m.add([a.cue])
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[0])
    var silent = false
    try await until { silent = silent || !m.isPlaying; return m.currentID == ids[2] }
    #expect(!silent && m.current?.title == "Ścieżka 3")
    m.stop()
}
