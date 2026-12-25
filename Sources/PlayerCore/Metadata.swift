import AVFoundation
import AudioToolbox

public struct Metadata: Sendable {
    public var title: String?
    public var artist: String?
    public var duration: Double = 0
    public var artwork: Data?
    public var album: String?
    public var genre: String?
    public var year: String?

    /// Uzupełnia utwór tagami. Ścieżki CUE mają własne opisy z arkusza — bierzemy tylko czas.
    public func fill(_ track: Track) -> Track {
        var track = track
        if let start = track.start {
            if track.end == nil, duration > start { track.duration = duration - start }
            return track
        }
        if let title, !title.isEmpty { track.title = title }
        track.artist = artist ?? ""
        track.album = album ?? ""
        track.genre = genre ?? ""
        track.year = year ?? ""
        track.duration = duration
        return track
    }

    public static func read(_ url: URL, artwork: Bool = true) async -> Metadata {
        var result = Metadata()
        if Decoder.isNative(url) {
            await readNative(url, into: &result)
            // Tagi w WAV i AIFF systemowe biblioteki gubią albo psują polskie znaki.
            if ["wav", "aif", "aiff"].contains(url.pathExtension.lowercased())
                || (result.title == nil && result.artist == nil) { probe(url, into: &result) }
        } else {
            probe(url, into: &result)
        }
        if artwork, result.artwork == nil {
            let folder = url.deletingLastPathComponent()
            result.artwork = ["cover.jpg", "folder.jpg", "cover.png", "front.jpg"].lazy
                .compactMap { try? Data(contentsOf: folder.appendingPathComponent($0)) }.first
        }
        return result
    }

    /// Tagi (klucze małymi literami) i czas przez ffprobe.
    static func ffprobe(_ url: URL) -> (duration: Double, tags: [String: String])? {
        guard let tool = Tools.find("ffprobe") else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = tool
        process.arguments = ["-v", "error", "-of", "json", "-show_entries", "format=duration:format_tags:stream_tags", "file:" + url.path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let format = json["format"] as? [String: Any]
        // OGG i Opus trzymają tagi przy strumieniu, reszta przy kontenerze.
        let streams = (json["streams"] as? [[String: Any]] ?? []).compactMap { $0["tags"] as? [String: String] }
        var tags: [String: String] = [:]
        for group in [format?["tags"] as? [String: String] ?? [:]] + streams {
            for (key, value) in group where tags[key.lowercased()] == nil { tags[key.lowercased()] = value }
        }
        return (Double(format?["duration"] as? String ?? "") ?? 0, tags)
    }

    private static func probe(_ url: URL, into result: inout Metadata) {
        guard let found = ffprobe(url) else { return }
        if result.duration == 0 { result.duration = found.duration }
        result.title = found.tags["title"] ?? result.title
        result.artist = found.tags["artist"] ?? result.artist
        result.album = found.tags["album"] ?? result.album
        result.genre = found.tags["genre"] ?? result.genre
        result.year = found.tags["date"] ?? found.tags["year"] ?? result.year
    }

    private static func readNative(_ url: URL, into result: inout Metadata) async {
        let asset = AVURLAsset(url: url)
        for item in (try? await asset.load(.commonMetadata)) ?? [] {
            switch item.commonKey {
            case .commonKeyTitle: result.title = try? await item.load(.stringValue)
            case .commonKeyArtist: result.artist = try? await item.load(.stringValue)
            case .commonKeyAlbumName: result.album = try? await item.load(.stringValue)
            case .commonKeyArtwork: result.artwork = try? await item.load(.dataValue)
            default: break
            }
        }
        // FLAC i kilka innych formatów ma tagi widoczne tylko przez AudioToolbox.
        var id: AudioFileID?
        if AudioFileOpenURL(url as CFURL, .readPermission, 0, &id) == noErr, let id {
            var info: Unmanaged<CFDictionary>?
            var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
            if AudioFileGetProperty(id, kAudioFilePropertyInfoDictionary, &size, &info) == noErr,
               let tags = info?.takeRetainedValue() as? [String: Any] {
                result.title = result.title ?? tags["title"] as? String
                result.artist = result.artist ?? tags["artist"] as? String
                result.album = result.album ?? tags["album"] as? String
                result.genre = tags["genre"] as? String
                result.year = tags["year"] as? String ?? tags["recorded date"] as? String
            }
            AudioFileClose(id)
        }
        if let file = try? AVAudioFile(forReading: url) {
            result.duration = Double(file.length) / file.processingFormat.sampleRate
        }
    }
}
