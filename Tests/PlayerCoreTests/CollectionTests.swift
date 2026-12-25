import Foundation
import Testing
@testable import PlayerCore

private func three() throws -> [URL] { try [toneFile(3), toneFile(3), toneFile(3)] }

@MainActor @Test func queueComesFirstAndIsUsedUp() throws {
    let m = freshModel()
    m.add(try three())
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[0])
    m.toggleQueued([ids[2]])
    #expect(m.queuePosition(ids[2]) == 1)
    m.next()
    #expect(m.currentID == ids[2] && m.queue.isEmpty)
    m.toggleQueued([ids[1]])
    m.toggleQueued([ids[1]])
    #expect(m.queue.isEmpty)
    m.stop()
}

@MainActor @Test func queueCanJumpToAnotherPlaylistAndRemovalClearsIt() throws {
    let m = freshModel()
    m.add(try three())
    let first = m.playlist.tracks.map(\.id)
    m.newPlaylist()
    m.add(try three())
    let second = m.playlist.tracks.map(\.id)
    m.toggleQueued([second[1]])
    m.select(0)
    m.play(first[0])
    m.next()
    #expect(m.currentID == second[1])
    m.next()
    #expect(m.currentID == second[2])     // dalej od miejsca, do którego skoczyliśmy
    m.select(0)
    m.toggleQueued([first[2]])
    m.remove([first[2]])
    #expect(m.queue.isEmpty)
    m.stop()
}

@MainActor @Test func ratingBelongsToTheFileAndSurvivesRestart() throws {
    let dir = tempDir()
    let url = try toneFile(1)
    let m = freshModel(dir)
    m.add([url, url])
    m.setRating(9, for: m.playlist.tracks[0])
    #expect(m.rating(m.playlist.tracks[1]) == 5)
    m.setRating(3, for: m.playlist.tracks[0])
    m.save()
    let again = freshModel(dir)
    #expect(again.rating(again.playlist.tracks[0]) == 3)
}

@MainActor @Test func playIsCountedAfterHalfOfTheTrack() async throws {
    let m = freshModel()
    m.add([try toneFile(2)])
    let t = m.playlist.tracks[0]
    m.play(t.id)
    try await Task.sleep(for: .milliseconds(400))
    #expect(m.stats(t).playCount == 0)
    try await until { m.stats(t).playCount == 1 }
    #expect(m.stats(t).lastPlayed != nil)
    try await until { !m.isPlaying }
    #expect(m.stats(t).playCount == 1)
}

@MainActor @Test func bookmarkReturnsToTheSamePlaceEvenIfTheTrackLeftTheList() throws {
    let m = freshModel()
    m.add(try three())
    let ids = m.playlist.tracks.map(\.id)
    m.play(ids[1])
    m.seek(to: 2)
    m.addBookmark()
    #expect(m.library.bookmarks.count == 1 && abs(m.library.bookmarks[0].position - 2) < 0.1)
    m.play(ids[0])
    m.play(m.library.bookmarks[0])
    #expect(m.currentID == ids[1] && abs(m.meters.position - 2) < 0.1)
    m.remove([ids[1]])
    m.stop()
    m.play(m.library.bookmarks[0])
    #expect(m.current?.url == m.library.bookmarks[0].track.url && m.playlist.tracks.count == 3)
    m.removeBookmark(m.library.bookmarks[0].id)
    #expect(m.library.bookmarks.isEmpty)
    m.stop()
}
