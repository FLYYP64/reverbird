import AVFoundation
import Testing
@testable import PlayerCore

private let dir: URL = {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("model-" + UUID().uuidString)
    try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}()

private func good(_ name: String) throws -> URL {
    let url = dir.appendingPathComponent(name + ".wav")
    if FileManager.default.fileExists(atPath: url.path) { return url }
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100 * 3)!
    buffer.frameLength = buffer.frameCapacity
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    return url
}

private func bad(_ name: String) throws -> URL {
    let url = dir.appendingPathComponent(name + ".mp3")
    try Data("zepsuty".utf8).write(to: url)
    return url
}

@MainActor private func model(_ urls: [URL]) -> PlayerModel {
    let m = PlayerModel(stateFile: dir.appendingPathComponent(UUID().uuidString + ".json"))
    m.setVolume(0)
    m.add(urls)
    return m
}

@MainActor @Test func brokenFileIsSkipped() throws {
    let m = model([try bad("a"), try good("b")])
    m.play(m.playlist.tracks[0].id)
    #expect(m.currentID == m.playlist.tracks[1].id)
    #expect(m.isPlaying)
    #expect(m.message?.contains("a") == true)
    m.stop()
}

@MainActor @Test func allBrokenStopsEvenWithRepeatAll() throws {
    let m = model([try bad("c"), try bad("d")])
    m.library.repeatMode = .all
    m.togglePlay()
    #expect(!m.isPlaying)
    #expect(m.currentID == nil)
}

@MainActor @Test func removingThePlayingTrackKeepsPlayingAndContinuesFromItsPlace() throws {
    let m = model([try good("1"), try good("2"), try good("3")])
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[1])
    m.remove([ids[1]])
    #expect(m.isPlaying)
    m.next()
    #expect(m.currentID == ids[2])
    m.stop()
}

@MainActor @Test func playlistsSurviveRestart() throws {
    let file = dir.appendingPathComponent("restart.json")
    let m = PlayerModel(stateFile: file)
    m.add([try good("1")])
    m.newPlaylist()
    m.save()
    let again = PlayerModel(stateFile: file)
    #expect(again.library.playlists.count == 2)
    #expect(again.library.playlists[0].tracks.count == 1)
    #expect(again.library.selected == 1)
}
