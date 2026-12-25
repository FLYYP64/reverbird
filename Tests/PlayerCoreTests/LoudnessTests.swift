import Foundation
import Testing
@testable import PlayerCore

@Test func replayGainAndR128TagsAreUnderstood() {
    let rg = Loudness(tags: ["replaygain_track_gain": "-6.50 dB", "replaygain_track_peak": "0.25",
                             "replaygain_album_gain": "+2.00 dB", "replaygain_album_peak": "0.5"])
    #expect(rg.trackGain == -6.5 && rg.trackPeak == 0.25 && rg.albumGain == 2 && rg.albumPeak == 0.5)
    // R128 w Opusie: Q7.8 względem −23 LUFS, czyli +5 dB do poziomu ReplayGain.
    #expect(Loudness(tags: ["r128_track_gain": "-512"]).trackGain == 3)
}

@Test func gainFollowsTheModeAndNeverClips() {
    var l = Loudness()
    #expect(l.gain(for: .track) == 0 && l.gain(for: .peak) == 0)
    l.trackGain = 12
    l.trackPeak = 0.5                        // zapas tylko 6 dB
    #expect(abs(l.gain(for: .track) - 6.02) < 0.01)
    #expect(l.gain(for: .off) == 0)
    #expect(abs(l.gain(for: .peak) - 5.02) < 0.01)   // szczyt na −1 dBFS
    #expect(l.gain(for: .album) == l.gain(for: .track))   // brak tagu albumu
    l.albumGain = -3
    #expect(l.gain(for: .album) == -3)
}

@Test func untaggedFilesAreMeasured() async throws {
    let quiet = try toneFile(3, amplitude: 0.02), loud = try toneFile(3, amplitude: 0.9)
    let q = await Loudness.read(source: quiet, playable: quiet)
    let l = await Loudness.read(source: loud, playable: loud)
    #expect(abs((q.trackPeak ?? 0) - 0.02) < 0.005)
    #expect(q.gain(for: .track) > l.gain(for: .track) + 20)
}

@Test func tagsWinOverMeasurement() async throws {
    let wav = try toneFile(2)
    let flac = wav.deletingPathExtension().appendingPathExtension("flac")
    let p = Process()
    p.executableURL = Tools.find("ffmpeg")!
    p.arguments = ["-v", "error", "-y", "-i", wav.path, "-metadata", "REPLAYGAIN_TRACK_GAIN=-7.25 dB",
                   "-metadata", "REPLAYGAIN_TRACK_PEAK=0.5", flac.path]
    try p.run()
    p.waitUntilExit()
    let l = await Loudness.read(source: flac, playable: flac)
    #expect(l.trackGain == -7.25 && l.trackPeak == 0.5)
}

@MainActor @Test func engineGainChangesTheSignal() async throws {
    let url = try toneFile(2, amplitude: 0.02)
    func peak(_ gain: Float) async throws -> Float {
        let engine = AudioEngine()
        engine.volume = 0
        var peak: Float = 0
        engine.onLevels = { peak = max(peak, $0.max() ?? 0) }
        try engine.load(url, gain: gain)
        try engine.play()
        try await Task.sleep(for: .milliseconds(800))
        engine.stop()
        return peak
    }
    let plain = try await peak(0), boosted = try await peak(18)
    #expect(boosted > plain + 0.2)          // 18 dB to 0,3 skali widma
}

@MainActor @Test func modelMeasuresBeforePlayingAndShowsTheGain() async throws {
    let m = PlayerModel(stateFile: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    m.setVolume(0)
    m.add([try toneFile(4, amplitude: 0.02)])
    m.library.settings.normalization = .peak
    m.play(m.playlist.tracks[0].id)
    for _ in 0..<50 where !m.isPlaying { try await Task.sleep(for: .milliseconds(100)) }
    #expect(m.isPlaying)
    #expect(m.info.hasSuffix(String(format: "%+.1f dB", locale: .current, 24.0)))    // cichy plik: podbicie ograniczone do 24 dB
    m.library.settings.normalization = .off
    for _ in 0..<20 where m.info.hasSuffix("dB") { try await Task.sleep(for: .milliseconds(100)) }
    #expect(!m.info.hasSuffix("dB"))
    m.stop()
}
