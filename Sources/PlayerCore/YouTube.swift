import Foundation

/// Dźwięk z filmów na YouTube: pobiera go yt-dlp, uruchamiany jako osobny proces.
public enum YouTube {
    public struct Setup: Sendable {
        let downloader: URL, ffmpeg: URL
        let runtime: (name: String, url: URL)   // JavaScript, którym yt-dlp oblicza adres pliku

        /// Sprawdza wszystko przed pobieraniem: bez JavaScriptu YouTube zwykle odpowiada „403 Forbidden”.
        public static func find() throws -> Setup {
            guard let downloader = locate("yt-dlp") else {
                throw DecodeError(errorDescription: String(localized: "Potrzebny yt-dlp: brew install yt-dlp"))
            }
            guard let ffmpeg = Tools.find("ffmpeg") else {
                throw DecodeError(errorDescription: String(localized: "Potrzebny FFmpeg: brew install ffmpeg"))
            }
            for (name, program) in [("deno", "deno"), ("node", "node"), ("bun", "bun"), ("quickjs", "qjs")] {
                if let url = locate(program) { return Setup(downloader: downloader, ffmpeg: ffmpeg, runtime: (name, url)) }
            }
            throw DecodeError(errorDescription: String(localized: "Potrzebne środowisko JavaScript: brew install deno"))
        }

        /// yt-dlp bywa zainstalowany przez pip, a Deno i Bun własnym instalatorem — poza folderami Homebrew.
        private static func locate(_ name: String) -> URL? {
            if let url = Tools.find(name) { return url }
            let files = FileManager.default, home = files.homeDirectoryForCurrentUser
            func versions(_ folder: URL) -> [URL] {
                ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
            }
            let folders = [".local/bin", ".deno/bin", ".bun/bin"].map { home.appendingPathComponent($0) }
                + versions(URL(fileURLWithPath: "/Library/Frameworks/Python.framework/Versions")).map { $0.appendingPathComponent("bin") }
                + versions(home.appendingPathComponent("Library/Python")).map { $0.appendingPathComponent("bin") }
            return folders.map { $0.appendingPathComponent(name) }.first { files.isExecutableFile(atPath: $0.path) }
        }
    }

    /// YouTube ma tylko dźwięk stratny (Opus lub AAC): FLAC i WAV nie dodają jakości, ale jej też nie odejmują.
    public enum Format: String, CaseIterable, Codable, Sendable {
        case mp3, original, flac, wav

        fileprivate var arguments: [String] {
            switch self {
            // Okładka tylko tutaj: WAV jej nie obsługuje, a do FLAC i Opus yt-dlp potrzebuje dodatkowego modułu i bez niego zgłasza błąd.
            case .mp3: ["--audio-format", "mp3", "--audio-quality", "0", "--embed-thumbnail"]
            case .original: ["--audio-format", "best"]
            case .flac, .wav: ["--audio-format", rawValue]
            }
        }
    }

    /// Przeglądarki, z których yt-dlp umie wziąć zalogowaną sesję.
    public enum Browser: String, CaseIterable, Sendable {
        case safari, chrome, firefox, brave, edge, opera, vivaldi, chromium

        public var name: String { rawValue.capitalized }
        public var bundleID: String {
            switch self {
            case .safari: "com.apple.Safari"
            case .chrome: "com.google.Chrome"
            case .firefox: "org.mozilla.firefox"
            case .brave: "com.brave.Browser"
            case .edge: "com.microsoft.edgemac"
            case .opera: "com.operasoftware.Opera"
            case .vivaldi: "com.vivaldi.Vivaldi"
            case .chromium: "org.chromium.Chromium"
            }
        }
    }

    /// Adres filmu albo `nil`, gdy to nie YouTube.
    public static func address(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()),
              let host = url.host?.lowercased(), url.path.count > 1,
              ["youtube.com", "youtu.be"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        return url
    }

    /// Zapisuje dźwięk jednego filmu w najlepszej dostępnej jakości. Anulowanie zadania przerywa pobieranie.
    static func download(_ url: URL, into folder: URL, setup: Setup, format: Format = .mp3, browser: Browser? = nil,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let temp = files.temporaryDirectory.appendingPathComponent("youtube-\(UUID().uuidString)")
        defer { try? files.removeItem(at: temp) }      // niedokończone pliki nie trafiają do biblioteki

        let process = Process(), pipe = Pipe()
        process.executableURL = setup.downloader
        process.arguments = [
            "--ignore-config", "--no-playlist", "-f", "bestaudio/best",
            "-x", "--embed-metadata",
            "--ffmpeg-location", setup.ffmpeg.path, "--js-runtimes", "\(setup.runtime.name):\(setup.runtime.url.path)",
            // Skrypty yt-dlp do zadań YouTube: instalacja przez pip ich nie ma, więc pobiera je z własnego repozytorium.
            "--remote-components", "ejs:github",
            "-P", "home:\(folder.path)", "-P", "temp:\(temp.path)", "-o", "%(title).150B [%(id)s].%(ext)s",
            "--no-simulate", "--progress", "--newline", "--print", "after_move:FILE:%(filepath)s",
        ] + format.arguments + (browser.map { ["--cookies-from-browser", $0.rawValue] } ?? []) + ["--", url.absoluteString]
        // Python z python.org nie zna certyfikatów, dopóki się ich nie doinstaluje; wskazujemy systemowe.
        process.environment = ["SSL_CERT_FILE": "/etc/ssl/cert.pem"]
            .merging(ProcessInfo.processInfo.environment) { $1 }.merging(["PYTHONUTF8": "1"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        // Nie waitUntilExit(): w zadaniu asynchronicznym potrafi przegapić koniec procesu i czekać bez końca.
        let (ended, end) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in end.finish() }

        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try process.run()
            if Task.isCancelled { process.terminate() }
            // Zadanie bez dziedziczenia anulowania: czytamy do końca, a kończy je zamknięcie procesu.
            let output = Task.detached { () -> (String?, String?) in
                var saved: String?, complaint: String?
                for try await line in pipe.fileHandleForReading.bytes.lines {
                    if line.hasPrefix("FILE:") { saved = String(line.dropFirst(5)) }
                    else if line.hasPrefix("ERROR:") || line.contains("Operation not permitted") { complaint = line }
                    else if let percent = percent(line) { progress(percent) }
                }
                for await _ in ended {}
                return (saved, complaint)
            }
            let (saved, complaint) = try await output.value
            try Task.checkCancellation()
            guard process.terminationStatus == 0, let saved, files.fileExists(atPath: saved) else {
                throw DecodeError(errorDescription: complaint.map(explain) ?? String(localized: "Nie udało się pobrać dźwięku z YouTube."))
            }
            return URL(fileURLWithPath: saved)
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// Dwa błędy, na które użytkownik może coś poradzić; resztę pokazujemy tak, jak podał yt-dlp.
    private static func explain(_ complaint: String) -> String {
        if complaint.contains("not a bot") {
            return String(localized: "YouTube chce potwierdzenia, że nie jesteś botem. Spróbuj za jakiś czas albo wybierz przeglądarkę, w której masz zalogowane konto YouTube.")
        }
        if complaint.contains("Operation not permitted") {
            return String(localized: "macOS nie pozwala odczytać logowania z przeglądarki. Włącz Reverbird w: Ustawienia systemowe → Prywatność i ochrona → Pełny dostęp do dysku.")
        }
        return complaint
    }

    /// „[download]  42.5% of …” → 0.425
    private static func percent(_ line: String) -> Double? {
        guard line.hasPrefix("[download]"), let end = line.firstIndex(of: "%") else { return nil }
        return Double(line[..<end].dropFirst("[download]".count).trimmingCharacters(in: .whitespaces)).map { $0 / 100 }
    }
}

extension PlayerModel {
    /// Pobiera dźwięk i dokłada go do biblioteki. Naraz trwa jedno pobieranie, także po zamknięciu okna.
    public func downloadFromYouTube(_ url: URL, setup: YouTube.Setup? = nil) {
        guard youTubeProgress == nil else { return }
        let folder = youTubeFolder, format = library.settings.youTubeFormat
        let browser = YouTube.Browser(rawValue: library.settings.youTubeBrowser)
        youTubeProgress = 0
        message = nil
        youTubeTask = Task {
            do {
                let file = try await YouTube.download(url, into: folder, setup: setup ?? .find(), format: format, browser: browser) { value in
                    Task { @MainActor in if self.youTubeProgress != nil { self.youTubeProgress = value } }
                }
                addFolders([folder])      // znany folder nie dubluje się, a i tak jest skanowany od nowa
                message = String(localized: "Dodano do biblioteki: \(file.lastPathComponent)")
            } catch is CancellationError {
                message = String(localized: "Przerwano pobieranie.")
            } catch { message = error.localizedDescription }
            youTubeProgress = nil
        }
    }

    public func cancelYouTube() { youTubeTask?.cancel() }
}
