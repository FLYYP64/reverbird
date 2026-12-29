import Foundation
import Testing
@testable import PlayerCore

/// Udawany yt-dlp: zapisuje argumenty obok siebie i robi to, co każe skrypt.
private func fakeTools(_ script: String) throws -> YouTube.Setup {
    let dir = tempDir()
    let tool = dir.appendingPathComponent("yt-dlp")
    try """
    #!/bin/sh
    printf '%s\\n' "$@" > "$(dirname "$0")/arguments"
    while [ $# -gt 0 ]; do case "$1" in -P) shift; case "$1" in home:*) out="${1#home:}";; esac;; esac; shift; done
    \(script)
    """.write(to: tool, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    return YouTube.Setup(downloader: tool, ffmpeg: URL(fileURLWithPath: "/x/ffmpeg"),
                         runtime: ("deno", URL(fileURLWithPath: "/x/deno")))
}

private let success = """
echo '[download]  42.5% of 3.00MiB at 1.00MiB/s ETA 00:01'
echo dzwiek > "$out/Tytul [abc].mp3"
echo "FILE:$out/Tytul [abc].mp3"
"""

@Test func onlyYouTubeAddressesAreAccepted() {
    for good in ["https://www.youtube.com/watch?v=abc", " youtu.be/abc ", "https://music.youtube.com/watch?v=abc&list=x",
                 "https://m.youtube.com/shorts/abc"] {
        #expect(YouTube.address(good) != nil, "\(good)")
    }
    for bad in ["", "https://example.com/watch?v=abc", "https://youtube.com.zly.pl/x", "file:///etc/passwd", "--exec rm",
                "https://youtube.com"] {
        #expect(YouTube.address(bad) == nil, "\(bad)")
    }
}

@Test func downloadGivesTheFileAndProgress() async throws {
    let setup = try fakeTools(success)
    let folder = tempDir()
    let seen = Recorder()
    let file = try await YouTube.download(URL(string: "https://youtu.be/abc")!, into: folder, setup: setup) { seen.add($0) }
    #expect(file.lastPathComponent == "Tytul [abc].mp3" && FileManager.default.fileExists(atPath: file.path))
    #expect(seen.values == [0.425])
    let arguments = try String(contentsOf: setup.downloader.deletingLastPathComponent().appendingPathComponent("arguments"), encoding: .utf8)
        .split(separator: "\n").map(String.init)
    #expect(arguments.contains("--no-playlist") && arguments.contains("mp3") && arguments.contains("deno:/x/deno"))
    #expect(Array(arguments.suffix(2)) == ["--", "https://youtu.be/abc"])
}

@Test func downloadFailureShowsTheToolsError() async throws {
    let setup = try fakeTools("echo 'ERROR: unable to download video data: HTTP Error 403: Forbidden' >&2; exit 1")
    await #expect {
        _ = try await YouTube.download(URL(string: "https://youtu.be/abc")!, into: tempDir(), setup: setup) { _ in }
    } throws: { $0.localizedDescription.contains("403") }
}

@Test func blockedDownloadsExplainWhatToDo() async throws {
    func failure(_ line: String) async throws -> String {
        let setup = try fakeTools("echo \"\(line)\" >&2; exit 1")
        do { _ = try await YouTube.download(URL(string: "https://youtu.be/abc")!, into: tempDir(), setup: setup) { _ in } }
        catch { return error.localizedDescription }
        return ""
    }
    let bot = try await failure("ERROR: [youtube] abc: Sign in to confirm you’re not a bot. Use --cookies-from-browser")
    #expect(!bot.isEmpty && !bot.contains("ERROR"))
    let access = try await failure("PermissionError: [Errno 1] Operation not permitted: Cookies.binarycookies")
    #expect(!access.isEmpty && !access.contains("Errno"))
}

@MainActor @Test func chosenBrowserIsPassedOnAndRemembered() async throws {
    for browser in ["", "firefox"] {
        let setup = try fakeTools(success)
        let m = freshModel()
        m.library.settings.youTubeBrowser = browser
        m.downloadFromYouTube(URL(string: "https://youtu.be/abc")!, setup: setup)
        await m.youTubeTask?.value
        let arguments = try String(contentsOf: setup.downloader.deletingLastPathComponent().appendingPathComponent("arguments"), encoding: .utf8)
        #expect(arguments.contains("--cookies-from-browser\nfirefox\n") == !browser.isEmpty)
        #expect(arguments.contains("--cookies-from-browser") == !browser.isEmpty)
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(m.library.settings)).youTubeBrowser == browser)
    }
}

@MainActor @Test(arguments: [(YouTube.Format.mp3, "mp3"), (.original, "best"), (.flac, "flac"), (.wav, "wav")])
func chosenFormatIsPassedOnAndRemembered(format: YouTube.Format, name: String) async throws {
    let setup = try fakeTools(success)
    let m = freshModel()
    m.library.settings.youTubeFormat = format
    m.downloadFromYouTube(URL(string: "https://youtu.be/abc")!, setup: setup)
    await m.youTubeTask?.value
    let arguments = try String(contentsOf: setup.downloader.deletingLastPathComponent().appendingPathComponent("arguments"), encoding: .utf8)
    #expect(arguments.contains("--audio-format\n\(name)\n") && arguments.contains("--embed-thumbnail") == (format == .mp3))
    #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(m.library.settings)).youTubeFormat == format)
    #expect(try JSONDecoder().decode(Settings.self, from: Data("{}".utf8)).youTubeFormat == .mp3)
}

@Test func cancellingStopsTheDownload() async throws {
    let setup = try fakeTools("exec sleep 30")
    let folder = tempDir()
    let task = Task { try await YouTube.download(URL(string: "https://youtu.be/abc")!, into: folder, setup: setup) { _ in } }
    try await Task.sleep(for: .milliseconds(500))
    let start = Date()
    task.cancel()
    await #expect(throws: (any Error).self) { _ = try await task.value }
    #expect(Date().timeIntervalSince(start) < 5)
}

@MainActor @Test func downloadedSoundLandsInTheLibrary() async throws {
    let setup = try fakeTools(success)
    let m = freshModel()
    m.youTubeFolder = tempDir()
    m.downloadFromYouTube(URL(string: "https://youtu.be/abc")!, setup: setup)
    #expect(m.youTubeProgress != nil)
    await m.youTubeTask?.value
    #expect(m.youTubeProgress == nil && m.library.folders == [m.youTubeFolder])
    #expect(m.message?.contains("Tytul [abc].mp3") == true)
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Double] = []
    var values: [Double] { lock.withLock { all } }
    func add(_ value: Double) { lock.withLock { all.append(value) } }
}
