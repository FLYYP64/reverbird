import Foundation
import Testing
@testable import PlayerCore

/// Szum z rytmem ma wysokie tony jak muzyka; `coder` przepuszcza go po drodze przez koder stratny.
private func recording(_ name: String, in dir: URL, filter: String = "anull", coder: (ext: String, arguments: [String])? = nil) throws -> URL {
    func ffmpeg(_ arguments: [String]) throws {
        let p = Process()
        p.executableURL = Tools.find("ffmpeg")!
        p.arguments = ["-v", "error", "-y"] + arguments
        try p.run()
        p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }
    let source = dir.appendingPathComponent("\(name)-src.wav"), flac = dir.appendingPathComponent("\(name).flac")
    try ffmpeg(["-f", "lavfi", "-i", "anoisesrc=c=pink:a=0.5:d=8:r=44100:seed=7,tremolo=f=2:d=0.9,\(filter)", "-ac", "2", source.path])
    guard let coder else { try ffmpeg(["-i", source.path, flac.path]); return flac }
    let lossy = dir.appendingPathComponent("\(name).\(coder.ext)")
    try ffmpeg(["-i", source.path] + coder.arguments + [lossy.path])
    try ffmpeg(["-i", lossy.path, flac.path])
    return flac
}

@Test func realRecordingsAreNotAccused() async throws {
    let dir = tempDir()
    for (name, filter) in [("bright", "anull"), ("soft", "lowpass=f=8000:p=2"), ("steep", "lowpass=f=12000:p=2,lowpass=f=14000:p=2")] {
        #expect(try await LosslessCheck.run(Track(url: try recording(name, in: dir, filter: filter)))?.verdict == .clean, "\(name)")
    }
    let dark = try recording("dark", in: dir, filter: "lowpass=f=1000:p=2,lowpass=f=1000:p=2,lowpass=f=1000:p=2")
    #expect(try await LosslessCheck.run(Track(url: dark))?.verdict == .unknown)
}

@Test func filesMadeFromLossyOnesAreFound() async throws {
    let dir = tempDir()
    let mp3 = try await LosslessCheck.run(Track(url: try recording("mp3", in: dir, coder: ("mp3", ["-b:a", "128k"]))))
    #expect(mp3?.verdict == .suspect && (15000...18000).contains(mp3?.cutoff ?? 0))
    for (name, coder) in [("m320", ("mp3", ["-b:a", "320k"])), ("opus", ("opus", ["-c:a", "libopus", "-b:a", "128k"]))] {
        #expect(try await LosslessCheck.run(Track(url: try recording(name, in: dir, coder: coder)))?.verdict == .uncertain, "\(name)")
    }
    #expect(try await LosslessCheck.run(Track(url: dir.appendingPathComponent("mp3.mp3"))) == nil)      // stratny i nie udaje
    await #expect(throws: (any Error).self) { try await LosslessCheck.run(Track(url: dir.appendingPathComponent("brak.flac"))) }
}

@MainActor @Test func checkResultsStayWithTracks() async throws {
    let dir = tempDir(), m = freshModel()
    let fake = Track(url: try recording("fake", in: dir, coder: ("mp3", ["-b:a", "128k"])))
    let real = Track(url: try recording("real", in: dir)), lossy = Track(url: dir.appendingPathComponent("fake.mp3"))
    m.setRating(4, for: fake)
    m.checkLossless([fake, real, lossy, Track(url: dir.appendingPathComponent("brak.flac"))])
    #expect(m.isChecking)
    await m.checkTask?.value
    #expect(!m.isChecking && m.losslessCheck(fake)?.verdict == .suspect && m.losslessCheck(real)?.verdict == .clean)
    #expect(m.losslessCheck(lossy) == nil && m.rating(fake) == 4)
    let saved = try JSONDecoder().decode(TrackStats.self, from: JSONEncoder().encode(m.stats(fake)))
    #expect(saved == m.stats(fake))
    #expect(try JSONDecoder().decode(TrackStats.self, from: Data(#"{"rating":3,"playCount":1}"#.utf8)).lossless == nil)
}
