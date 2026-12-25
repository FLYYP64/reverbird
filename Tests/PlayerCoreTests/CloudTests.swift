import Foundation
import Testing
@testable import PlayerCore

private func multistatus(_ entries: [(href: String, folder: Bool, size: Int)]) -> Data {
    let items = entries.map { entry in
        "<D:response><D:href>\(entry.href)</D:href><D:propstat><D:prop><D:resourcetype>"
        + (entry.folder ? "<D:collection/>" : "") + "</D:resourcetype><D:getcontentlength>\(entry.size)</D:getcontentlength>"
        + "</D:prop></D:propstat></D:response>"
    }.joined()
    return Data("<?xml version=\"1.0\"?><D:multistatus xmlns:D=\"DAV:\">\(items)</D:multistatus>".utf8)
}

@Test func listingKeepsFoldersAndAudioFromTheSameServer() {
    let base = URL(string: "https://cloud.example/dav/Muzyka/")!
    let found = WebDAV.parse(multistatus([
        ("/dav/Muzyka/", true, 0),                                        // sam folder
        ("/dav/Muzyka/Rock/", true, 0),
        ("/dav/Muzyka/Za%C5%BC%C3%B3%C5%82%C4%87.mp3", false, 1234),
        ("/dav/Muzyka/notatki.txt", false, 5),
        ("https://zly.example/x.mp3", false, 5),
    ]), base: base)
    #expect(found.map(\.name) == ["Rock", "Zażółć.mp3"])
    #expect(found[0].isFolder && !found[1].isFolder && found[1].size == 1234)
    #expect(found[1].url.host == "cloud.example")
}

@MainActor @Test func browsingAndDownloadingFromAServer() async throws {
    let server = try TestServer()
    let mp3 = try Data(contentsOf: makeAudio(tempDir().appendingPathComponent("s.mp3")))
    server.serve("/dav/", .init(body: multistatus([("/dav/", true, 0), ("/dav/a.mp3", false, mp3.count),
                                                    ("/dav/%2E%2E%2F%2E%2E%2Fucieczka.mp3", false, mp3.count)])))
    server.serve("/dav/a.mp3", .init(body: mp3))
    server.serve("/dav/%2E%2E%2F%2E%2E%2Fucieczka.mp3", .init(body: mp3))
    server.serve("/zamkniete/", .init(status: "401 Unauthorized"))
    let m = freshModel()
    m.cloudFolder = tempDir()
    let account = CloudServer(name: "Test/../dom", url: server.url("/dav/"), user: "")
    let entries = try await WebDAV.list(account.url, user: "", password: "")
    #expect(entries.count == 2)
    let files = try await m.fetch(entries, from: account, password: "")
    #expect(files.count == 2)
    for file in files {
        #expect(file.path.hasPrefix(m.cloudFolder.path + "/") && !file.path.contains("/../"))
        let saved = try Data(contentsOf: file)
        #expect(saved == mp3)
    }
    await #expect(throws: (any Error).self) { try await WebDAV.list(server.url("/zamkniete/"), user: "x", password: "y") }
}
