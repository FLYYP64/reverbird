import Foundation

public enum TagField: String, CaseIterable, Sendable {
    case title, artist, album, albumArtist = "album_artist", genre, year = "date", number = "track", comment
}

extension Tools {
    /// Uruchamia FFmpeg w tle; rzuca błąd z ostatnią linijką tego, co narzeka.
    static func ffmpeg(_ arguments: [String]) async throws {
        guard let tool = find("ffmpeg") else { throw DecodeError(errorDescription: String(localized: "Potrzebny FFmpeg: brew install ffmpeg")) }
        try await Task.detached(priority: .userInitiated) {
            let process = Process(), pipe = Pipe()
            process.executableURL = tool
            process.arguments = ["-v", "error", "-nostdin"] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = pipe
            try process.run()
            let complaint = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let line = String(decoding: complaint, as: UTF8.self).split(separator: "\n").last.map(String.init)
                throw DecodeError(errorDescription: line ?? String(localized: "FFmpeg zakończył się błędem."))
            }
        }.value
    }
}

/// Edycja tagów. Oryginał jest podmieniany dopiero, gdy nowy plik powstał w całości.
public enum TagEditor {
    static let writable: Set<String> = ["mp3", "m4a", "m4b", "mp4", "flac", "ogg", "oga", "opus", "wav", "aif", "aiff",
                                        "wma", "wv", "mka"]

    public static func canWrite(_ url: URL) -> Bool { writable.contains(url.pathExtension.lowercased()) }

    public static func read(_ url: URL) throws -> [TagField: String] {
        guard let found = Metadata.ffprobe(url) else { throw DecodeError(errorDescription: String(localized: "Nie można odczytać tagów.")) }
        var tags: [TagField: String] = [:]
        for field in TagField.allCases { tags[field] = found.tags[field.rawValue] }
        tags[.year] = tags[.year] ?? found.tags["year"]
        return tags
    }

    /// Zmienia tylko podane pola; pusta wartość usuwa tag.
    public static func write(_ changes: [TagField: String], to url: URL) async throws {
        guard !changes.isEmpty else { return }
        let ext = url.pathExtension.lowercased()
        guard canWrite(url) else { throw DecodeError(errorDescription: String(localized: "Nie umiem zapisać tagów w formacie \(ext.uppercased()).")) }
        guard let before = Metadata.ffprobe(url), before.duration > 0 else {
            throw DecodeError(errorDescription: String(localized: "Plik wygląda na uszkodzony — nie ruszam go."))
        }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".tagi-\(UUID().uuidString).\(url.pathExtension)")
        defer { try? FileManager.default.removeItem(at: temp) }

        let flag = ["ogg", "oga", "opus"].contains(ext) ? "-metadata:s:a:0" : "-metadata"
        var arguments = ["-i", "file:" + url.path, "-map", "0", "-c", "copy"]
        for (field, value) in changes { arguments += [flag, "\(field.rawValue)=\(value)"] }
        if ["aif", "aiff"].contains(ext) { arguments += ["-write_id3v2", "1"] }
        if ext == "mp3" { arguments += ["-id3v2_version", "3"] }
        try await Tools.ffmpeg(arguments + ["file:" + temp.path])

        guard let after = Metadata.ffprobe(temp), abs(after.duration - before.duration) < 1 else {
            throw DecodeError(errorDescription: String(localized: "Nowy plik wyszedł niepełny — oryginał zostaje."))
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }
}
