import Foundation

public enum AudioFormat: String, CaseIterable, Sendable {
    case mp3, aac, flac, alac, wav, aiff, opus

    public var fileExtension: String { self == .aac || self == .alac ? "m4a" : rawValue }
    public var isLossy: Bool { [.mp3, .aac, .opus].contains(self) }

    fileprivate func codec(_ bitrate: Int) -> [String] {
        let rate = ["-b:a", "\(bitrate)k"]
        return switch self {
        case .mp3: ["-c:a", "libmp3lame"] + rate + ["-id3v2_version", "3"]
        case .aac: ["-c:a", "aac"] + rate
        case .opus: ["-c:a", "libopus"] + rate
        case .flac: ["-c:a", "flac"]
        case .alac: ["-c:a", "alac"]
        case .wav: ["-c:a", "pcm_s16le"]
        case .aiff: ["-c:a", "pcm_s16be", "-write_id3v2", "1"]
        }
    }

    /// Formaty, do których można przenieść okładkę.
    fileprivate var keepsCover: Bool { [.mp3, .aac, .flac, .alac].contains(self) }
}

public struct ConvertOptions: Sendable {
    public var format: AudioFormat
    public var bitrate: Int          // kb/s, tylko dla stratnych
    public var folder: URL
    public init(format: AudioFormat, bitrate: Int = 192, folder: URL) {
        (self.format, self.bitrate, self.folder) = (format, bitrate, folder)
    }
}

public enum Converter {
    /// Zapisuje utwór w nowym formacie; istniejących plików nie nadpisuje.
    @discardableResult
    public static func convert(_ track: Track, options: ConvertOptions) async throws -> URL {
        let format = options.format
        try FileManager.default.createDirectory(at: options.folder, withIntermediateDirectories: true)
        let part = options.folder.appendingPathComponent(".konwersja-\(UUID().uuidString).\(format.fileExtension)")
        defer { try? FileManager.default.removeItem(at: part) }

        func run(_ input: URL) async throws {
            var arguments: [String] = []
            if let start = track.start { arguments += ["-ss", String(start)] }
            if let end = track.end { arguments += ["-to", String(end)] }
            arguments += ["-i", "file:" + input.path, "-map", "0:a:0"]
            if format.keepsCover && track.start == nil {
                arguments += ["-map", "0:v?", "-c:v", "copy", "-disposition:v", "attached_pic"]
            }
            arguments += format.codec(options.bitrate)
            // Opisy z listy (ważne dla CUE i formatów, których tagów FFmpeg nie przeniesie).
            if track.start != nil {
                for (key, value) in [("title", track.title), ("artist", track.artist), ("album", track.album),
                                     ("genre", track.genre), ("date", track.year)] where !value.isEmpty {
                    arguments += ["-metadata", "\(key)=\(value)"]
                }
            } else {
                arguments += ["-map_metadata", "0"]
                if ["ogg", "oga", "opus"].contains(input.pathExtension.lowercased()) { arguments += ["-map_metadata", "0:s:a:0"] }
            }
            try await Tools.ffmpeg(arguments + ["file:" + part.path])
        }

        guard FileManager.default.fileExists(atPath: track.url.path) else {
            throw DecodeError(errorDescription: String(localized: "Nie ma pliku \(track.url.lastPathComponent)."))
        }
        do { try await run(track.url) }
        catch {
            // MIDI i moduły trackerowe: najpierw dekoduje je odtwarzacz.
            let decoded = try await Decoder.playable(track.url)
            guard decoded != track.url else { throw error }
            try? FileManager.default.removeItem(at: part)
            try await run(decoded)
        }

        let name = fileName(track)
        var target = options.folder.appendingPathComponent("\(name).\(format.fileExtension)")
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = options.folder.appendingPathComponent("\(name) (\(number)).\(format.fileExtension)")
            number += 1
        }
        try FileManager.default.moveItem(at: part, to: target)
        return target
    }

    /// Ścieżki CUE nazywamy od tytułu, zwykłe pliki zachowują nazwę.
    static func fileName(_ track: Track) -> String {
        let raw = track.start == nil ? track.url.deletingPathExtension().lastPathComponent : track.display
        let clean = raw.map { "/:\\".contains($0) ? "-" : $0 }
        return String(String(clean).drop { $0 == "." }.prefix(120))
    }
}
