import Foundation
import Testing
@testable import PlayerCore

private func rss(_ items: String) -> Data {
    Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>
    <title>Mój &amp; podcast</title>\(items)</channel></rss>
    """.utf8)
}

@Test func feedGivesEpisodesFromRssAndAtom() throws {
    let feed = try #require(Feed.parse(rss("""
    <item><title><![CDATA[Odcinek 1]]></title><guid>g1</guid><pubDate>Wed, 02 Dec 2026 10:00:00 +0100</pubDate>
      <itunes:duration>1:02:03</itunes:duration><enclosure url="http://x/1.mp3" type="audio/mpeg"/></item>
    <item><title>Bez dźwięku</title><guid>g2</guid></item>
    <item><title>Zły adres</title><enclosure url="file:///etc/passwd"/></item>
    <item><title>Odcinek 3</title><itunes:duration>90</itunes:duration><enclosure url="https://x/3.m4a"/></item>
    """)))
    #expect(feed.title == "Mój & podcast" && feed.episodes.map(\.title) == ["Odcinek 1", "Odcinek 3"])
    #expect(feed.episodes.map(\.duration) == [3723, 90] && feed.episodes[0].id == "g1" && feed.episodes[1].id == "https://x/3.m4a")
    #expect(feed.episodes[0].date != nil && feed.episodes[1].date == nil)

    let atom = try #require(Feed.parse(Data("""
    <feed xmlns="http://www.w3.org/2005/Atom"><title>Atom</title>
    <entry><title>A</title><id>a1</id><updated>2026-01-02T03:04:05Z</updated><link rel="enclosure" href="http://x/a.mp3"/></entry></feed>
    """.utf8)))
    #expect(atom.title == "Atom" && atom.episodes.map(\.id) == ["a1"] && atom.episodes[0].date != nil)
    #expect(Feed.parse(Data("<html><body>nie kanał".utf8)) == nil)
}

@MainActor @Test func subscribingDownloadingAndRefreshing() async throws {
    let server = try TestServer()
    let mp3 = try Data(contentsOf: makeAudio(tempDir().appendingPathComponent("s.mp3")))
    func item(_ n: Int) -> String {
        "<item><title>../Odcinek \(n)</title><guid>g\(n)</guid><enclosure url=\"\(server.url("/\(n).mp3").absoluteString)\"/></item>"
    }
    server.serve("/1.mp3", .init(headers: ["Content-Type: audio/mpeg"], body: mp3))
    server.serve("/feed", .init(body: rss(item(1))))
    let m = freshModel()
    m.podcastsFolder = tempDir()
    try await m.subscribe(server.url("/feed"))
    try await m.subscribe(server.url("/feed"))              // drugi raz nie dubluje
    #expect(m.library.podcasts.count == 1 && m.library.podcasts[0].episodes.count == 1)
    let podcast = m.library.podcasts[0].id

    try await m.download("g1", of: podcast)
    let file = try #require(m.library.podcasts[0].episodes[0].file)
    let saved = try Data(contentsOf: file)
    #expect(file.path.hasPrefix(m.podcastsFolder.path + "/") && saved == mp3)
    m.playEpisode("g1", of: podcast)
    #expect(m.current?.url == file && m.current?.title == "../Odcinek 1")
    m.stop()

    server.serve("/feed", .init(body: rss(item(2) + item(1))))
    await m.refreshPodcasts()
    #expect(m.library.podcasts[0].episodes.map(\.id) == ["g2", "g1"] && m.library.podcasts[0].episodes[1].file == file)
    await #expect(throws: (any Error).self) { try await m.download("g2", of: podcast) }     // 404
    #expect(m.library.podcasts[0].episodes[0].file == nil)
    await #expect(throws: (any Error).self) { try await m.subscribe(server.url("/nic")) }
    m.unsubscribe(podcast)
    #expect(m.library.podcasts.isEmpty && FileManager.default.fileExists(atPath: file.path))
}
