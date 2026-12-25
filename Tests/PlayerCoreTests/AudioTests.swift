import AVFoundation
import Testing
@testable import PlayerCore

private func wav(seconds: Double) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(44100 * seconds))!
    buffer.frameLength = buffer.frameCapacity
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    return url
}

@MainActor @Test func brokenFileThrows() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
    try Data("to nie jest muzyka".utf8).write(to: url)
    #expect(throws: (any Error).self) { try AudioEngine().load(url) }
}

@MainActor @Test func playsSeeksPausesAndReportsTheEnd() async throws {
    let engine = AudioEngine()
    engine.volume = 0
    var finished = 0
    engine.onFinish = { finished += 1 }
    try engine.load(try wav(seconds: 2))
    #expect(abs(engine.duration - 2) < 0.01)
    try engine.play()
    try await Task.sleep(for: .milliseconds(500))
    #expect(engine.position > 0.2)
    engine.pause()
    let paused = engine.position
    try await Task.sleep(for: .milliseconds(200))
    #expect(engine.position == paused)
    engine.seek(to: 1.7)
    #expect(abs(engine.position - 1.7) < 0.01)
    #expect(finished == 0)          // przewijanie to nie koniec utworu
    try engine.play()
    try await Task.sleep(for: .seconds(1))
    #expect(finished == 1)
    #expect(!engine.isPlaying)
}
