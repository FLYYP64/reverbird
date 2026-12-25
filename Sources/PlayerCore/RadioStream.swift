import AVFoundation

public struct Station: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var url: URL

    public init(name: String, url: URL) { (self.name, self.url) = (name, url) }

    /// Adres wpisany ręcznie: tylko http(s), schemat można pominąć.
    public static func address(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else { return nil }
        return url
    }

    public static var builtIn: [Station] { [
        Station(name: "Radio Paradise", url: URL(string: "https://stream.radioparadise.com/mp3-192")!),
        Station(name: "SomaFM Groove Salad", url: URL(string: "https://ice1.somafm.com/groovesalad-128-mp3")!),
    ] }
}

extension Track {
    public var isStream: Bool { !url.isFileURL }
}

/// Wycina tytuły (protokół ICY) spomiędzy bajtów audio.
struct IcyParser {
    let interval: Int
    private var left: Int             // ile audio do następnego bloku
    private var expected: Int?        // długość bloku z tytułem, gdy go zbieramy
    private var block = Data()

    init(interval: Int) { (self.interval, left) = (interval, interval) }

    mutating func feed(_ data: Data) -> (audio: Data, titles: [String]) {
        guard interval > 0 else { return (data, []) }
        var audio = Data(), titles: [String] = []
        var rest = data[...]
        while !rest.isEmpty {
            if let expected {
                let part = rest.prefix(expected - block.count)
                block += part
                rest = rest.dropFirst(part.count)
                if block.count == expected {
                    if let title = Self.title(block) { titles.append(title) }
                    self.expected = nil
                    left = interval
                }
            } else if left > 0 {
                let part = rest.prefix(left)
                audio += part
                rest = rest.dropFirst(part.count)
                left -= part.count
            } else {
                let size = Int(rest.removeFirst()) * 16
                if size == 0 { left = interval } else { expected = size; block = Data() }
            }
        }
        return (audio, titles)
    }

    private static func title(_ block: Data) -> String? {
        let bytes = block.prefix { $0 != 0 }
        guard let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .windowsCP1250),
              let start = text.range(of: "StreamTitle='"),
              let end = text.range(of: "';", range: start.upperBound..<text.endIndex) else { return nil }
        return String(text[start.upperBound..<end.lowerBound])
    }
}

/// Strony nagłówkowe Ogg z początku strumienia — bez nich nagranie zaczęte w środku nie zagra.
func oggHeaders(_ data: Data) -> Data? {
    let bytes = [UInt8](data)
    var at = 0
    while at + 27 <= bytes.count, bytes[at..<at + 4].elementsEqual("OggS".utf8) {
        let segments = Int(bytes[at + 26])
        guard at + 27 + segments <= bytes.count else { return nil }
        // Pozycja 0 (albo -1) oznacza stronę bez dźwięku.
        let granule = bytes[at + 6..<at + 14]
        if !(granule.allSatisfy { $0 == 0 } || granule.allSatisfy { $0 == 255 }) {
            return at > 0 ? Data(bytes[..<at]) : nil
        }
        at += 27 + segments + bytes[at + 27..<at + 27 + segments].reduce(0) { $0 + Int($1) }
    }
    return nil
}

/// Ile buforów czeka w silniku; pilnuje, by dekoder nie wyprzedził grania.
private final class Backlog: @unchecked Sendable {
    private let lock = NSCondition()
    private var count = 0
    private var closed = false

    func take() -> Bool {
        lock.lock(); defer { lock.unlock() }
        while count >= 100 && !closed { lock.wait() }
        count += 1
        return !closed
    }
    func give() { lock.lock(); count -= 1; lock.signal(); lock.unlock() }
    func close() { lock.lock(); closed = true; lock.broadcast(); lock.unlock() }
}

/// Jedno połączenie z radiem: pobiera, wycina tytuły, nagrywa i dekoduje przez FFmpeg.
/// Wszystkie zdarzenia przychodzą na główny wątek.
final class RadioStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Info { var name: String?; var kbps: Int?; var codec: String }
    static let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!

    var onStart: (Info) -> Void = { _ in }
    /// Nagrywaj od pierwszego bajtu (ustawiane przed `connect`).
    var recordFromStart: (folder: URL, name: String)?
    var onAudio: (AVAudioPCMBuffer, _ done: @escaping @Sendable () -> Void) -> Void = { _, done in done() }
    var onTitle: (String) -> Void = { _ in }
    var onEnd: (_ error: String?) -> Void = { _ in }

    private var url: URL
    private var session: URLSession?
    private var parser = IcyParser(interval: 0)
    private var process: Process?
    private var input: FileHandle?
    private let backlog = Backlog()
    private let lock = NSLock()
    private var recording: FileHandle?
    private var start = Data()            // początek strumienia (dla nagłówków Ogg)
    private var fileExtension = "mp3"
    private var playlist: Data?           // zbieramy .pls/.m3u zamiast grać
    private var redirects = 0
    private var stopped = false
    private(set) var recordingFile: URL?

    init(url: URL) {
        self.url = url
        super.init()
        signal(SIGPIPE, SIG_IGN)          // FFmpeg może skończyć, zanim przestaniemy pisać
    }

    func connect() {
        if lock.withLock({ stopped }) { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("1", forHTTPHeaderField: "Icy-MetaData")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
        session?.dataTask(with: request).resume()
        // „Stop” mógł przyjść w trakcie przechodzenia z listy na właściwy adres.
        if lock.withLock({ stopped }) { session?.invalidateAndCancel() }
    }

    func stop() {
        lock.withLock { stopped = true }
        stopRecording()
        backlog.close()
        session?.invalidateAndCancel()
        if process?.isRunning == true { process?.terminate() }
    }

    // MARK: Nagrywanie

    /// Zapisuje strumień tak, jak przychodzi — bez ponownego kodowania.
    func record(into folder: URL, name: String) -> URL? {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let clean = String(name.map { "/:\\".contains($0) ? "-" : $0 }.drop { $0 == "." }.prefix(80))
        let file = folder.appendingPathComponent("\(clean) \(stamp.string(from: Date())).\(fileExtension)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return lock.withLock {
            let head = fileExtension == "ogg" ? oggHeaders(start) ?? Data() : Data()
            guard process != nil, FileManager.default.createFile(atPath: file.path, contents: head),
                  let handle = try? FileHandle(forWritingTo: file) else { return nil }
            _ = try? handle.seekToEnd()
            recording = handle
            recordingFile = file
            return file
        }
    }

    func stopRecording() {
        lock.withLock {
            try? recording?.close()
            recording = nil
            recordingFile = nil
        }
    }

    // MARK: Sieć

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        if let status = http?.statusCode, status >= 400 {
            completionHandler(.cancel)
            return finish(String(localized: "serwer odpowiedział \(status)"))
        }
        func header(_ name: String) -> String? { http?.value(forHTTPHeaderField: name) }
        let type = (header("Content-Type") ?? "").lowercased()
        let ext = url.pathExtension.lowercased()
        if type.contains("scpls") || type.contains("mpegurl") || ["pls", "m3u", "m3u8"].contains(ext) {
            playlist = Data()
            return completionHandler(.allow)
        }
        parser = IcyParser(interval: Int(header("icy-metaint") ?? "") ?? 0)
        fileExtension = type.contains("ogg") || type.contains("opus") ? "ogg" : type.contains("aac") ? "aac" : "mp3"
        do { try startDecoder("pipe:0") }
        catch {
            completionHandler(.cancel)
            return finish(error.localizedDescription)
        }
        let info = Info(name: header("icy-name"), kbps: Int(header("icy-br")?.split(separator: ",").first ?? ""),
                        codec: fileExtension.uppercased())
        if let wanted = recordFromStart { _ = record(into: wanted.folder, name: wanted.name) }
        report { $0.onStart(info) }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if playlist != nil {
            playlist!.append(data)
            if playlist!.count > 200_000 { dataTask.cancel(); finish(String(localized: "to nie wygląda na listę stacji")) }
            return
        }
        let part = parser.feed(data)
        for title in part.titles { report { $0.onTitle(title) } }
        lock.withLock {
            if start.count < 65536 { start += part.audio }
            try? recording?.write(contentsOf: part.audio)
        }
        try? input?.write(contentsOf: part.audio)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let playlist, error == nil {
            self.playlist = nil
            return follow(String(decoding: playlist, as: UTF8.self))
        }
        if process == nil { return finish(error?.localizedDescription ?? String(localized: "brak danych")) }
        try? input?.close()               // FFmpeg dokończy to, co ma, i sam zgłosi koniec
    }

    private func follow(_ text: String) {
        if text.contains("#EXT-X-") {     // HLS: FFmpeg sam pobiera kolejne kawałki
            do {
                try startDecoder(url.absoluteString)
                return report { $0.onStart(Info(codec: "HLS")) }
            } catch { return finish(error.localizedDescription) }
        }
        redirects += 1
        let next = text.split(whereSeparator: \.isNewline)
            .map { line -> String in
                let line = line.trimmingCharacters(in: .whitespaces)
                return line.lowercased().hasPrefix("file") ? String(line.drop { $0 != "=" }.dropFirst()) : line
            }
            .lazy.filter { $0.lowercased().hasPrefix("http") }.compactMap { URL(string: $0) }.first
        guard let next, redirects <= 3 else { return finish(String(localized: "lista nie zawiera adresu stacji")) }
        url = next
        session?.finishTasksAndInvalidate()
        connect()
    }

    // MARK: Dekoder

    private func startDecoder(_ source: String) throws {
        guard let tool = Tools.find("ffmpeg") else { throw DecodeError(errorDescription: String(localized: "Radio wymaga: brew install ffmpeg")) }
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = tool
        process.arguments = ["-v", "quiet", "-probesize", "32768", "-analyzeduration", "500000", "-i", source,
                             "-vn", "-f", "f32le", "-ar", "44100", "-ac", "2", "pipe:1"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        lock.withLock { (self.process, input) = (process, stdin.fileHandleForWriting) }
        if lock.withLock({ stopped }) { process.terminate() }
        let output = stdout.fileHandleForReading
        Thread.detachNewThread { [weak self, backlog] in
            var pending = Data()
            let block = 4096 * 8
            var got = false
            while true {
                let data = output.availableData
                if data.isEmpty { break }
                pending += data
                while pending.count >= block {
                    let buffer = Self.buffer(pending.prefix(block))
                    pending = Data(pending.dropFirst(block))
                    guard backlog.take() else { return }
                    got = true
                    self?.report { stream in stream.onAudio(buffer) { backlog.give() } }
                }
            }
            self?.finish(got ? nil : String(localized: "nie udało się zdekodować strumienia"))
        }
    }

    private static func buffer(_ data: Data) -> AVAudioPCMBuffer {
        let frames = data.count / 8
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        let left = buffer.floatChannelData![0], right = buffer.floatChannelData![1]
        data.withUnsafeBytes { raw in
            for i in 0..<frames {
                left[i] = raw.loadUnaligned(fromByteOffset: i * 8, as: Float.self)
                right[i] = raw.loadUnaligned(fromByteOffset: i * 8 + 4, as: Float.self)
            }
        }
        return buffer
    }

    // MARK: Zdarzenia

    private func report(_ event: @escaping (RadioStream) -> Void) {
        DispatchQueue.main.async { [self] in
            if !lock.withLock({ stopped }) { event(self) }
        }
    }

    private func finish(_ error: String?) {
        report { stream in
            stream.onEnd(error)
            stream.stop()
        }
    }
}
