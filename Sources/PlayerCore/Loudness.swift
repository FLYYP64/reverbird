import Foundation

public enum Normalization: String, Codable, CaseIterable, Sendable { case off, track, album, peak }

/// Głośność utworu: z tagów ReplayGain albo zmierzona.
public struct Loudness: Equatable, Sendable {
    public var trackGain, trackPeak, albumGain, albumPeak: Double?

    public init() {}

    /// Klucze tagów małymi literami.
    public init(tags: [String: String]) {
        func number(_ key: String) -> Double? { tags[key].flatMap { Double($0.split(separator: " ").first ?? "") } }
        trackGain = number("replaygain_track_gain") ?? number("r128_track_gain").map { $0 / 256 + 5 }
        albumGain = number("replaygain_album_gain") ?? number("r128_album_gain").map { $0 / 256 + 5 }
        trackPeak = number("replaygain_track_peak")
        albumPeak = number("replaygain_album_peak")
    }

    /// Poprawka w dB; nigdy większa, niż pozwala szczyt utworu.
    public func gain(for mode: Normalization) -> Float {
        func headroom(_ peak: Double?) -> Double? {
            guard let peak, peak > 0 else { return nil }
            return -20 * log10(peak)
        }
        let gain: Double?
        switch mode {
        case .off: gain = nil
        case .peak: gain = headroom(trackPeak).map { $0 - 1 }
        case .track: gain = trackGain.map { min($0, headroom(trackPeak) ?? $0) }
        case .album:
            if let albumGain { gain = min(albumGain, headroom(albumPeak) ?? albumGain) }
            else { return self.gain(for: .track) }
        }
        return Float(min(max(gain ?? 0, -24), 24))
    }

    /// `source` ma tagi; `playable` to plik, który da się zmierzyć (np. zdekodowane MIDI).
    public static func read(source: URL, playable: URL) async -> Loudness {
        await Task.detached(priority: .userInitiated) {
            var result = Loudness(tags: Metadata.ffprobe(source)?.tags ?? [:])
            if result.trackGain == nil || result.trackPeak == nil {
                let measured = measure(playable)
                result.trackGain = result.trackGain ?? measured["track_gain"]
                result.trackPeak = result.trackPeak ?? measured["track_peak"]
            }
            return result
        }.value
    }

    /// Pomiar algorytmem ReplayGain z FFmpeg (bez FFmpeg zostają same tagi).
    private static func measure(_ url: URL) -> [String: Double] {
        guard let tool = Tools.find("ffmpeg") else { return [:] }
        let process = Process(), pipe = Pipe()
        process.executableURL = tool
        process.arguments = ["-nostdin", "-hide_banner", "-nostats", "-i", "file:" + url.path,
                             "-vn", "-af", "replaygain", "-f", "null", "-"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = pipe
        guard (try? process.run()) != nil else { return [:] }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        var values: [String: Double] = [:]
        for line in text.split(separator: "\n") {
            for key in ["track_gain", "track_peak"] {
                if let range = line.range(of: key + " = ") {
                    values[key] = Double(line[range.upperBound...].split(separator: " ").first ?? "")
                }
            }
        }
        return values
    }
}
