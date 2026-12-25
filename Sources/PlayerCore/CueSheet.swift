import Foundation

/// Arkusz CUE: jeden duży plik audio pocięty na ścieżki.
public enum CueSheet {
    /// Ścieżki z arkusza; puste, gdy brakuje pliku audio albo arkusz jest do niczego.
    public static func tracks(in url: URL) -> [Track] {
        guard let data = try? Data(contentsOf: url), let text = decode(data) else { return [] }
        let folder = url.deletingLastPathComponent()
        var album = "", albumArtist = "", genre = "", year = ""
        var file: URL?
        var tracks: [Track] = []
        var pending: (track: Track?, title: String, artist: String)?

        func close() {
            if let track = pending?.track, track.start != nil {
                var t = track
                t.title = pending!.title.isEmpty ? String(localized: "Ścieżka \(tracks.count + 1)") : pending!.title
                t.artist = pending!.artist.isEmpty ? albumArtist : pending!.artist
                (t.album, t.genre, t.year) = (album, genre, year)
                tracks.append(t)
            }
            pending = nil
        }

        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            let command = line.prefix { $0 != " " }.uppercased()
            var rest = line.dropFirst(command.count).trimmingCharacters(in: .whitespaces)
            var value: String {
                if rest.hasPrefix("\""), let end = rest.lastIndex(of: "\""), end != rest.startIndex {
                    return String(rest[rest.index(after: rest.startIndex)..<end])
                }
                return rest
            }
            switch command {
            case "REM":
                let key = rest.prefix { $0 != " " }.uppercased()
                rest = rest.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
                if key == "GENRE" { genre = value }
                if key == "DATE" { year = value }
            case "FILE":
                close()
                if rest.hasPrefix("\"") { file = find(value, in: folder) }
                else { file = find(rest.split(separator: " ").dropLast().joined(separator: " "), in: folder) }
            case "TRACK":
                close()
                pending = (file.map { Track(url: $0) }, "", "")
            case "TITLE": if pending == nil { album = value } else { pending!.title = value }
            case "PERFORMER": if pending == nil { albumArtist = value } else { pending!.artist = value }
            case "INDEX":
                let parts = rest.split(separator: " ")
                guard parts.count == 2, Int(parts[0]) == 1 else { break }
                let time = parts[1].split(separator: ":").compactMap { Int($0) }
                if time.count == 3 { pending?.track?.start = Double(time[0] * 60 + time[1]) + Double(time[2]) / 75 }
            default: break
            }
        }
        close()
        for i in tracks.indices where i + 1 < tracks.count && tracks[i + 1].url == tracks[i].url {
            tracks[i].end = tracks[i + 1].start
            tracks[i].duration = tracks[i].end! - tracks[i].start!
        }
        return tracks
    }

    /// Polskie arkusze bywają w UTF-16 albo Windows-1250.
    private static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1250)
    }

    /// Arkusz często wskazuje „.wav”, choć płyta leży jako FLAC — szukamy po nazwie.
    private static func find(_ name: String, in folder: URL) -> URL? {
        let name = String(name.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "")
        let exact = folder.appendingPathComponent(name)
        if !name.isEmpty, FileManager.default.fileExists(atPath: exact.path) { return exact }
        let base = exact.deletingPathExtension()
        return AudioFiles.extensions.sorted().lazy.map { base.appendingPathExtension($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
