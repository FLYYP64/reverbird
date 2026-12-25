import Foundation
import Testing
@testable import PlayerCore

private func track(_ name: String) -> Track { Track(url: URL(fileURLWithPath: "/m/\(name).mp3")) }
private func ids(_ n: Int) -> [UUID] { (0..<n).map { _ in UUID() } }

@Test func sameFileTwiceGivesTwoEntries() {
    var p = Playlist(name: "A")
    p.add([track("x"), track("x")])
    #expect(p.tracks.count == 2)
    #expect(p.tracks[0].id != p.tracks[1].id)
}

@Test func nextStopsAtEndUnlessRepeatAll() {
    let t = ids(2)
    var o = PlayOrder()
    #expect(o.next(after: t[0], in: t, auto: true) == t[1])
    #expect(o.next(after: t[1], in: t, auto: true) == nil)
    o.repeatMode = .all
    #expect(o.next(after: t[1], in: t, auto: true) == t[0])
}

@Test func repeatOneOnlyAppliesToAutomaticAdvance() {
    let t = ids(2)
    var o = PlayOrder()
    o.repeatMode = .one
    #expect(o.next(after: t[0], in: t, auto: true) == t[0])
    #expect(o.next(after: t[0], in: t, auto: false) == t[1])
}

@Test func shufflePlaysEveryTrackOnceThenStops() {
    let t = ids(8)
    var o = PlayOrder()
    o.shuffle = true
    var seen = [t[3]]
    while let n = o.next(after: seen.last, in: t, auto: true), seen.count < 20 { seen.append(n) }
    #expect(seen.count == 8)
    #expect(Set(seen) == Set(t))
    #expect(o.previous(before: seen[7], in: t) == seen[6])
}

@Test func previousGoesBackAndStaysAtStart() {
    let t = ids(2)
    var o = PlayOrder()
    #expect(o.previous(before: t[1], in: t) == t[0])
    #expect(o.previous(before: t[0], in: t) == t[0])
    #expect(o.next(after: nil, in: [], auto: false) == nil)
}

@Test func removingPlayingTrackRemembersItsPlace() {
    var p = Playlist(name: "A")
    p.add([track("a"), track("b"), track("c")])
    let b = p.tracks[1].id, c = p.tracks[2].id
    #expect(p.survivor(after: b, removing: [b]) == c)
    #expect(p.survivor(after: c, removing: [c]) == nil)
}

@Test func searchAndSort() {
    var p = Playlist(name: "A")
    var a = track("zz"); a.title = "Beta"; a.artist = "Łąka"
    var b = track("yy"); b.title = "alfa"
    p.add([a, b])
    #expect(p.matching("laka").map(\.title) == ["Beta"])
    #expect(p.matching("").count == 2)
    p.sort(by: .title)
    #expect(p.tracks.map(\.title) == ["alfa", "Beta"])
}

@Test func collectsAudioFromFoldersInNaturalOrder() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sub = dir.appendingPathComponent("sub")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    for n in ["10.MP3", "2.flac", "okladka.jpg", ".ukryty.mp3", "sub/1.wav"] {
        try Data().write(to: dir.appendingPathComponent(n))
    }
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(AudioFiles.collect([dir]).map(\.lastPathComponent) == ["2.flac", "10.MP3", "1.wav"])
}

@Test func libraryRoundTripsAndSurvivesCorruption() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    defer {
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: file.appendingPathExtension("bak"))
    }
    var lib = Library()
    lib.playlists[0].add([track("a")])
    lib.volume = 0.3
    try lib.save(to: file)
    #expect(Library.load(from: file) == lib)
    try Data("{oops".utf8).write(to: file)
    #expect(Library.load(from: file).playlists[0].tracks.isEmpty)
    #expect(FileManager.default.fileExists(atPath: file.appendingPathExtension("bak").path))
}

@Test func spectrumPutsToneInTheRightBar() {
    let analyzer = Spectrum(size: 2048, bars: 24)
    let silent = analyzer.levels([Float](repeating: 0, count: 2048), sampleRate: 44100)
    #expect(silent.allSatisfy { $0 == 0 })
    let tone = (0..<2048).map { Float(sin(2 * Double.pi * 1000 * Double($0) / 44100)) }
    let l = analyzer.levels(tone, sampleRate: 44100)
    let peak = l.indices.max { l[$0] < l[$1] }!
    #expect((11...14).contains(peak))   // 1 kHz przy skali log 40 Hz–16 kHz
    #expect(l.allSatisfy { (0...1).contains($0) })
}
