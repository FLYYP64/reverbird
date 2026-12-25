import AVFoundation
import Testing
@testable import PlayerCore

/// Sinus w obu kanałach; `right` to mnożnik prawego (−1 = dźwięk tylko „z boków”).
func toneFile(_ seconds: Double, hz: Double = 1000, amplitude: Float = 0.5, right: Float = 1,
              lead: Double = 0, tail: Double = 0) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    let total = AVAudioFrameCount(44100 * (lead + seconds + tail))
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total)!
    buffer.frameLength = total
    for i in 0..<Int(total) {
        let t = Double(i) / 44100
        let value = t >= lead && t < lead + seconds ? amplitude * Float(sin(2 * .pi * hz * t)) : 0
        buffer.floatChannelData![0][i] = value
        buffer.floatChannelData![1][i] = value * right
    }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    return url
}

private func sine(_ hz: Double, _ n: Int = 44100) -> [Float] {
    (0..<n).map { 0.5 * Float(sin(2 * .pi * hz * Double($0) / 44100)) }
}

private func run(_ fx: FXProcessor, _ left: inout [Float], _ right: inout [Float]) {
    let n = left.count
    left.withUnsafeMutableBufferPointer { l in
        right.withUnsafeMutableBufferPointer { r in fx.process(l.baseAddress!, r.baseAddress!, count: n) }
    }
}

private func rms(_ x: some Collection<Float>) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot() }

@Test func neutralProcessorLeavesSamplesAlone() {
    var l = sine(440), r = sine(880)
    run(FXProcessor(sampleRate: 44100), &l, &r)
    #expect(l == sine(440) && r == sine(880))
}

@Test func voiceRemovalCancelsCentreButKeepsSidesAndBass() {
    func result(_ hz: Double, side: Float) -> Float {
        let fx = FXProcessor(sampleRate: 44100)
        fx.removeVoice = true
        var l = sine(hz), r = sine(hz).map { $0 * side }
        run(fx, &l, &r)
        return rms(l.dropFirst(4410)) / rms(sine(hz))
    }
    #expect(result(1000, side: 1) < 0.25)    // wokal na środku znika
    #expect(result(1000, side: -1) > 0.9)    // boki zostają
    #expect(result(50, side: 1) > 0.7)       // bas ze środka zostaje
}

@Test(arguments: ["chorus", "flanger", "enhancer"])
func modulationEffectsChangeTheSoundWithoutBlowingUp(name: String) {
    let fx = FXProcessor(sampleRate: 44100)
    if name == "chorus" { fx.chorus = 1 }
    if name == "flanger" { fx.flanger = 1 }
    if name == "enhancer" { fx.enhancer = 1 }
    var l = sine(4000), r = sine(4000)
    for _ in 0..<3 { l = sine(4000); r = sine(4000); run(fx, &l, &r) }
    #expect(zip(l, sine(4000)).contains { abs($0 - $1) > 0.05 })
    #expect(l.allSatisfy { $0.isFinite && abs($0) < 2 })
}

@MainActor private func levelPeak(_ url: URL, _ effects: Effects) async throws -> Float {
    let engine = AudioEngine()
    engine.volume = 0
    engine.effects = effects
    var peak: Float = 0
    engine.onLevels = { peak = max(peak, $0.max() ?? 0) }
    try engine.load(url)
    try engine.play()
    try await Task.sleep(for: .milliseconds(800))
    engine.stop()
    return peak
}

@MainActor @Test func customUnitSitsInTheSignalPath() async throws {
    let url = try toneFile(2)
    var effects = Effects()
    #expect(try await levelPeak(url, effects) > 0.7)
    effects.removeVoice = true
    #expect(try await levelPeak(url, effects) < 0.6)
}

@MainActor @Test func allEffectsTogetherStillPlay() async throws {
    let effects = Effects(echo: 1, reverb: 1, chorus: 1, flanger: 1, enhancer: 1, bass: 12, tempo: 1.2, pitch: 3, speed: 0.9)
    #expect(try await levelPeak(try toneFile(2), effects) > 0.2)
}

@MainActor @Test(arguments: ["tempo", "speed"])
func fasterPlaybackMovesThePositionFaster(name: String) async throws {
    let engine = AudioEngine()
    engine.volume = 0
    var effects = Effects()
    if name == "tempo" { effects.tempo = 2 } else { effects.speed = 2 }
    engine.effects = effects
    try engine.load(try toneFile(5))
    try engine.play()
    try await Task.sleep(for: .seconds(1))
    #expect(engine.position > 1.5 && engine.position < 2.6)
    #expect(engine.rate == 2)
    engine.stop()
}

@Test func effectsAreSavedAndOldStateStaysNeutral() throws {
    let old = try JSONDecoder().decode(Library.self, from: Data(#"{"playlists":[{"id":"00000000-0000-0000-0000-000000000001","name":"A","tracks":[]}]}"#.utf8))
    #expect(old.effects == Effects())
    var lib = Library()
    lib.effects.reverb = 0.4
    lib.effects.removeVoice = true
    #expect(try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(lib)) == lib)
}
