import AVFoundation
import Testing
@testable import PlayerCore

/// Czeka, aż warunek się spełni; zwraca, ile to trwało.
@MainActor @discardableResult
private func wait(_ timeout: Double = 8, until condition: () -> Bool) async throws -> Double {
    let began = Date()
    while !condition() && -began.timeIntervalSinceNow < timeout { try await Task.sleep(for: .milliseconds(30)) }
    #expect(condition())
    return -began.timeIntervalSinceNow
}

private func sleep(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

private func broken() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
    try Data("zepsuty".utf8).write(to: url)
    return url
}

@MainActor private func model(_ urls: [URL], _ change: (inout Library) -> Void = { _ in }) -> PlayerModel {
    let m = PlayerModel(stateFile: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    change(&m.library)
    m.setVolume(0)
    m.add(urls)
    return m
}

@Test func silenceAtTheEdgesIsFound() throws {
    let bounds = Silence.bounds(try AVAudioFile(forReading: try toneFile(1, lead: 1, tail: 1)))
    #expect(abs(bounds.lowerBound - 44100) < 500)
    #expect(abs(bounds.upperBound - 88200) < 500)
    let silent = try AVAudioFile(forReading: try toneFile(1, amplitude: 0))
    #expect(Silence.bounds(silent) == 0..<silent.length)
}

@MainActor @Test func trimmedSilenceIsNotPlayed() async throws {
    let engine = AudioEngine()
    engine.volume = 0
    var finished = 0
    engine.onFinish = { finished += 1 }
    try engine.load(try toneFile(1, lead: 2, tail: 3), trim: true)
    #expect(abs(engine.position - 2) < 0.05 && abs(engine.end - 3) < 0.05 && abs(engine.duration - 6) < 0.01)
    try engine.play()
    let took = try await wait { finished == 1 }
    #expect(took < 2)
}

@MainActor @Test func pauseAndStopFadeButRespondAtOnce() async throws {
    let engine = AudioEngine()
    engine.volume = 0
    engine.fade = 0.3
    try engine.load(try toneFile(5))
    try engine.play()
    try await sleep(0.5)
    engine.pause()
    #expect(!engine.isPlaying)
    try await sleep(0.6)
    let paused = engine.position
    try await sleep(0.2)
    #expect(paused > 0.5 && engine.position == paused)
    try engine.play()
    try await sleep(0.3)
    #expect(engine.position > paused + 0.1)
    engine.pause()
    try engine.play()                        // wznowienie w trakcie wyciszania
    try await sleep(0.6)
    #expect(engine.isPlaying && engine.position > paused + 0.5)
    engine.stop()
    #expect(!engine.isPlaying && engine.position == 0)
}

@MainActor @Test func crossfadeHandsOverToTheSecondDeck() async throws {
    let engine = AudioEngine()
    engine.volume = 0
    var finished = 0
    engine.onFinish = { finished += 1 }
    try engine.load(try toneFile(1.5))
    try engine.play()
    try await sleep(0.3)
    #expect(throws: (any Error).self) { try engine.crossfade(to: try broken(), seconds: 0.5) }
    #expect(engine.isPlaying && engine.duration == 1.5)          // zepsuty plik niczego nie przerywa
    try engine.crossfade(to: try toneFile(2.5), seconds: 0.5)
    #expect(engine.duration == 2.5 && engine.position < 0.2)
    try await sleep(1.6)                                          // pierwszy już by się skończył
    #expect(finished == 0 && engine.isPlaying)
    try await wait { finished == 1 }
}

@MainActor @Test func modelMixesIntoTheNextTrackBeforeTheEnd() async throws {
    let m = model([try toneFile(3), try toneFile(3)]) { $0.settings.crossfadeSeconds = 1 }
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[0])
    let took = try await wait { m.currentID == ids[1] }
    #expect(took < 2.8 && took > 1.5 && m.isPlaying)
    m.stop()
}

@MainActor @Test func lastTrackPlaysToItsEndWithCrossfadeOn() async throws {
    let m = model([try toneFile(2)]) { $0.settings.crossfadeSeconds = 1 }
    m.togglePlay()
    let took = try await wait { !m.isPlaying }
    #expect(took > 1.7)
}

@MainActor @Test func crossfadeLongerThanTheTrackDoesNotSkipIt() async throws {
    let m = model([try toneFile(2), try toneFile(2)]) { $0.settings.crossfadeSeconds = 10 }
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[0])
    let took = try await wait { m.currentID == ids[1] }
    #expect(took > 0.7)
    m.stop()
}

@MainActor @Test func pauseDuringCrossfadeStopsBothDecks() async throws {
    let m = model([try toneFile(3), try toneFile(3)]) { $0.settings.crossfadeSeconds = 1 }
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[0])
    try await wait { m.currentID == ids[1] }
    m.togglePlay()
    let position = m.meters.position
    try await sleep(1.5)
    #expect(!m.isPlaying && m.currentID == ids[1])
    #expect(abs(m.meters.position - position) < 0.2)
}

@MainActor @Test func brokenNextTrackIsSkippedWithCrossfadeOn() async throws {
    let m = model([try toneFile(2), try broken(), try toneFile(2)]) { $0.settings.crossfadeSeconds = 0.5 }
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[0])
    try await wait { m.currentID == ids[2] && m.isPlaying }
    m.stop()
}

@MainActor @Test func repeatOneKeepsCrossfadingIntoItself() async throws {
    let m = model([try toneFile(1.5)]) { $0.settings.crossfadeSeconds = 0.5 }
    m.library.repeatMode = .one
    m.togglePlay()
    try await sleep(4)
    #expect(m.isPlaying && m.meters.position < 1.5)
    m.stop()
}

@MainActor @Test func gapPausesBetweenTracksAndStopCancelsIt() async throws {
    let m = model([try toneFile(1), try toneFile(1)]) { $0.settings.gapSeconds = 1 }
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[0])
    try await wait { !m.isPlaying }
    #expect(m.currentID == ids[0])
    let gap = try await wait { m.currentID == ids[1] }
    #expect(gap > 0.7)
    m.play(ids[0])
    try await wait { !m.isPlaying }
    m.stop()
    try await sleep(1.4)
    #expect(!m.isPlaying && m.currentID == ids[0])
}

@Test func transitionsAreOffByDefault() throws {
    let s = try JSONDecoder().decode(PlayerCore.Settings.self, from: Data("{}".utf8))
    #expect(s.fadeSeconds == 0 && s.crossfadeSeconds == 0 && s.gapSeconds == 0 && !s.trimSilence)
}

@MainActor @Test func previousStillGoesBackWhenLeadingSilenceIsTrimmed() async throws {
    let m = model([try toneFile(2), try toneFile(2, lead: 5)]) { $0.settings.trimSilence = true }
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[1])
    m.previous()
    #expect(m.currentID == ids[0])
    m.stop()
}

@MainActor @Test func balanceStillWorksOnBothDecks() async throws {
    let engine = AudioEngine()
    engine.volume = 0
    engine.balance = 1                       // wszystko w prawo: lewy kanał (ten w widmie) cichnie
    var peak: Float = 0
    engine.onLevels = { peak = max(peak, $0.max() ?? 0) }
    try engine.load(try toneFile(2))
    try engine.play()
    try await sleep(0.5)
    #expect(peak < 0.1)
    try engine.crossfade(to: try toneFile(2), seconds: 0.2)
    try await sleep(0.6)
    #expect(peak < 0.1)
    engine.balance = 0
    try await sleep(0.4)
    #expect(peak > 0.7)
    engine.stop()
}
