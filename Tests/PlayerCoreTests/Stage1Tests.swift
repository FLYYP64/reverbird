import AVFoundation
import Testing
@testable import PlayerCore

private let dir: URL = {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("stage1-" + UUID().uuidString)
    try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}()

private func ffmpeg(_ name: String, _ codec: [String]) throws -> URL {
    let out = dir.appendingPathComponent(name)
    let p = Process()
    p.executableURL = Tools.find("ffmpeg")!
    p.arguments = ["-v", "error", "-y", "-f", "lavfi", "-i", "sine=duration=2", "-ac", "2",
                   "-metadata", "title=Tytuł", "-metadata", "artist=Ktoś"] + codec + [out.path]
    try p.run()
    p.waitUntilExit()
    #expect(p.terminationStatus == 0)
    return out
}

@Test func oldTenBandStateKeepsPlaylistsAndSpreadsGains() throws {
    let file = dir.appendingPathComponent("old.json")
    try Data(#"{"playlists":[{"id":"00000000-0000-0000-0000-000000000001","name":"Moja","tracks":[]}],"selected":0,"volume":0.5,"shuffle":true,"repeatMode":"all","eqEnabled":true,"eqGains":[6,0,0,0,0,0,0,0,0,-6]}"#.utf8).write(to: file)
    let lib = Library.load(from: file)
    #expect(lib.playlists[0].name == "Moja")
    #expect(lib.volume == 0.5 && lib.shuffle)
    #expect(lib.eqGains.count == 20)
    #expect(lib.eqGains.first == 6)
    #expect(lib.eqGains.last == -6)
    #expect(lib.settings == Settings())
}

@Test func equalizerHasTwentyBandsAndPresetsDoNotClip() {
    #expect(EQ.frequencies.count == 20)
    #expect(EQ.frequencies == EQ.frequencies.sorted())
    for p in EQ.presets {
        #expect(p.gains.count == 20)
        #expect(p.preamp <= -max(p.gains.max()!, 0) / 2)
    }
}

@MainActor @Test func customPresetsAreSavedReplacedAndDeleted() {
    let m = PlayerModel(stateFile: dir.appendingPathComponent("p.json"))
    m.setEQ(gains: [Float](repeating: 3, count: 20), enabled: true)
    m.setPreamp(-4)
    m.savePreset("Mój")
    m.setPreamp(-6)
    m.savePreset("Mój")
    #expect(m.library.userPresets.count == 1)
    m.apply(EQ.presets[0])
    m.apply(m.library.userPresets[0])
    #expect(m.library.preamp == -6 && m.library.eqGains[0] == 3)
    m.deletePreset("Mój")
    #expect(m.library.userPresets.isEmpty)
}

@Test(arguments: [("a.ogg", ["-c:a", "vorbis", "-strict", "experimental"]), ("a.opus", ["-c:a", "libopus"]), ("a.wv", ["-c:a", "wavpack"]),
                  ("a.tta", ["-c:a", "tta"]), ("a.wma", ["-c:a", "wmav2"]), ("a.ac3", ["-c:a", "ac3"]), ("a.mka", ["-c:a", "flac"])])
func foreignFormatsDecodeToSomethingPlayable(name: String, codec: [String]) async throws {
    let source = try ffmpeg(name, codec)
    #expect(AudioFiles.collect([source]) == [source])
    let playable = try await Decoder.playable(source)
    let file = try AVAudioFile(forReading: playable)
    #expect(abs(Double(file.length) / file.processingFormat.sampleRate - 2) < 0.2)
}

@Test func foreignFormatTagsAreRead() async throws {
    let meta = await Metadata.read(try ffmpeg("tags.ogg", ["-c:a", "vorbis", "-strict", "experimental"]))
    #expect(meta.title == "Tytuł" && meta.artist == "Ktoś")
    #expect(abs(meta.duration - 2) < 0.2)
}

@Test func midiIsRenderedWithSound() async throws {
    // Jedna nuta C4 przez 2 ćwierćnuty.
    let bytes: [UInt8] = [0x4D,0x54,0x68,0x64,0,0,0,6,0,0,0,1,0,96, 0x4D,0x54,0x72,0x6B,0,0,0,13,
                          0,0x90,60,100, 0x81,0x40,0x80,60,0, 0,0xFF,0x2F,0]
    let midi = dir.appendingPathComponent("n.mid")
    try Data(bytes).write(to: midi)
    let file = try AVAudioFile(forReading: try await Decoder.playable(midi))
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 22050)!
    try file.read(into: buffer)
    #expect((0..<Int(buffer.frameLength)).contains { abs(buffer.floatChannelData![0][$0]) > 0.01 })
}

@MainActor @Test func modelPlaysForeignFormatAfterDecodingAndSkipsBrokenOne() async throws {
    let broken = dir.appendingPathComponent("zly.ogg")
    try Data("nic".utf8).write(to: broken)
    let m = PlayerModel(stateFile: dir.appendingPathComponent("m.json"))
    m.setVolume(0)
    m.add([broken, try ffmpeg("dobry.opus", ["-c:a", "libopus"])])
    m.play(m.playlist.tracks[0].id)
    for _ in 0..<100 where !m.isPlaying { try await Task.sleep(for: .milliseconds(100)) }
    #expect(m.currentID == m.playlist.tracks[1].id)
    #expect(m.info.hasPrefix("OPUS"))
    m.stop()
}

@MainActor @Test func duplicatesCanBeRejected() throws {
    let a = try ffmpeg("dup.wav", [])
    let m = PlayerModel(stateFile: dir.appendingPathComponent("d.json"))
    m.library.settings.skipDuplicates = true
    m.add([a])
    m.add([a])
    #expect(m.playlist.tracks.count == 1)
}

@MainActor @Test func lastTrackAndPositionComeBack() throws {
    let file = dir.appendingPathComponent("r.json")
    let m = PlayerModel(stateFile: file)
    m.setVolume(0)
    m.library.settings.resumeOnStart = true
    m.add([try ffmpeg("res.wav", [])])
    m.play(m.playlist.tracks[0].id)
    m.seek(to: 1.2)
    m.togglePlay()
    m.save()
    let again = PlayerModel(stateFile: file)
    #expect(again.current?.id == m.currentID)
    #expect(!again.isPlaying)
    #expect(abs(again.meters.position - 1.2) < 0.1)
}

@Test func freshlyDecodedFilesSurviveLaterDecodes() async throws {
    var decoded: [URL] = []
    for i in 1...7 { decoded.append(try await Decoder.playable(try ffmpeg("seria\(i).opus", ["-c:a", "libopus"]))) }
    #expect(decoded.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
}
