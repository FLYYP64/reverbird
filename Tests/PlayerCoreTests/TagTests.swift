import Foundation
import Testing
@testable import PlayerCore

private func names(_ dir: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() }

@Test(arguments: ["mp3", "m4a", "flac", "opus", "wav", "aiff"])
func tagsAreWrittenAndTheRestIsKept(ext: String) async throws {
    let dir = tempDir()
    let url = try makeAudio(dir.appendingPathComponent("a.\(ext)"), ["-metadata", "title=Stary", "-metadata", "artist=Zostaje"])
    try await TagEditor.write([.title: "Nowy tytuł — żółć", .genre: "Jazz"], to: url)
    let tags = try TagEditor.read(url)
    #expect(tags[.title] == "Nowy tytuł — żółć" && tags[.genre] == "Jazz")
    if ext != "aiff" { #expect(tags[.artist] == "Zostaje") }
    let meta = await Metadata.read(url)
    #expect(meta.title == "Nowy tytuł — żółć" && abs(meta.duration - 2) < 0.2)
    #expect(try names(dir) == ["a.\(ext)"])          // żadnych plików roboczych
}

@Test func emptyValueRemovesTheTag() async throws {
    let url = try makeAudio(tempDir().appendingPathComponent("a.flac"), ["-metadata", "album=Do usunięcia"])
    try await TagEditor.write([.album: ""], to: url)
    #expect(try TagEditor.read(url)[.album] == nil)
}

@Test func coverArtSurvivesTagEditing() async throws {
    let dir = tempDir()
    let cover = dir.appendingPathComponent("c.png")
    try makeAudio(dir.appendingPathComponent("plain.mp3"))
    let p = Process()
    p.executableURL = Tools.find("ffmpeg")!
    let url = dir.appendingPathComponent("a.mp3")
    p.arguments = ["-v", "error", "-f", "lavfi", "-i", "color=red:size=64x64", "-frames:v", "1", cover.path]
    try p.run(); p.waitUntilExit()
    let q = Process()
    q.executableURL = Tools.find("ffmpeg")!
    q.arguments = ["-v", "error", "-i", dir.appendingPathComponent("plain.mp3").path, "-i", cover.path,
                   "-map", "0", "-map", "1", "-c", "copy", "-disposition:v", "attached_pic", url.path]
    try q.run(); q.waitUntilExit()
    #expect(await Metadata.read(url).artwork != nil)
    try await TagEditor.write([.title: "Z okładką"], to: url)
    #expect(await Metadata.read(url).artwork != nil)
}

@Test func failedWriteLeavesTheFileAlone() async throws {
    let dir = tempDir()
    let broken = dir.appendingPathComponent("zepsuty.flac")
    try Data("to nie jest flac".utf8).write(to: broken)
    let module = dir.appendingPathComponent("m.mod")
    try Data([1, 2, 3]).write(to: module)
    for url in [broken, module] {
        let before = try Data(contentsOf: url)
        await #expect(throws: (any Error).self) { try await TagEditor.write([.title: "x"], to: url) }
        #expect(try Data(contentsOf: url) == before)
    }
    #expect(try names(dir) == ["m.mod", "zepsuty.flac"])
}

@MainActor @Test func editedTagsShowUpOnThePlaylist() async throws {
    let url = try makeAudio(tempDir().appendingPathComponent("a.mp3"))
    let m = freshModel()
    m.add([url, url])
    try await m.writeTags([.title: "Po edycji", .artist: "Ktoś"], to: m.playlist.tracks[0])
    #expect(m.playlist.tracks.map(\.title) == ["Po edycji", "Po edycji"])
    #expect(m.playlist.tracks[1].artist == "Ktoś")
}

@Test(arguments: AudioFormat.allCases)
func conversionKeepsLengthAndTags(format: AudioFormat) async throws {
    let dir = tempDir(), out = tempDir()
    let url = try makeAudio(dir.appendingPathComponent("źródło.flac"), ["-metadata", "title=Tytuł", "-metadata", "artist=Ktoś"])
    let result = try await Converter.convert(Track(url: url), options: ConvertOptions(format: format, bitrate: 192, folder: out))
    #expect(result.pathExtension == format.fileExtension && result.deletingLastPathComponent().path == out.path)
    let meta = await Metadata.read(result)
    #expect(abs(meta.duration - 2) < 0.2, "\(meta.duration)")
    if format != .wav && format != .aiff { #expect(meta.title == "Tytuł" && meta.artist == "Ktoś") }
    #expect(try names(out) == [result.lastPathComponent])
}

@Test func conversionNeverOverwritesAndCutsCueTracks() async throws {
    let dir = tempDir(), out = tempDir()
    let url = try makeAudio(dir.appendingPathComponent("album.wav"), seconds: 4)
    var track = Track(url: url)
    (track.title, track.artist, track.start, track.end, track.duration) = ("Druga: część / 2", "A", 1, 2.5, 1.5)
    let options = ConvertOptions(format: .mp3, bitrate: 128, folder: out)
    let first = try await Converter.convert(track, options: options)
    let second = try await Converter.convert(track, options: options)
    #expect(first != second && !first.lastPathComponent.contains("/") && !first.lastPathComponent.contains(":"))
    let meta = await Metadata.read(first)
    #expect(abs(meta.duration - 1.5) < 0.2 && meta.title == "Druga: część / 2")
    await #expect(throws: (any Error).self) {
        try await Converter.convert(Track(url: dir.appendingPathComponent("brak.wav")), options: options)
    }
    #expect(try names(out).count == 2)
}
