import AVFoundation
import CryptoKit

public enum Tools {
    /// Aplikacja uruchomiona z Findera nie ma PATH z terminala, więc szukamy sami.
    public static func find(_ name: String) -> URL? {
        ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]
            .map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

public struct DecodeError: LocalizedError {
    public let errorDescription: String?
}

/// Formaty, których CoreAudio nie gra, zamieniamy na plik tymczasowy.
public enum Decoder {
    static let native: Set<String> = ["mp3", "m4a", "m4b", "aac", "flac", "wav", "aif", "aiff", "caf"]
    static let foreign: Set<String> = ["ogg", "oga", "opus", "spx", "ape", "wv", "wma", "mpc", "mp1", "mp2", "tta", "tak",
                                       "ac3", "eac3", "dts", "mka", "webm", "dsf", "dff", "aa3", "at3", "oma", "amr", "au", "ra"]
    static let midi: Set<String> = ["mid", "midi", "rmi"]
    static let tracker: Set<String> = ["mod", "xm", "it", "s3m", "mtm", "umx", "mo3"]
    public static var extensions: Set<String> { native.union(foreign).union(midi).union(tracker) }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var failures: [URL: DecodeError] = [:]
    private static let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Reverbird")

    public static func isNative(_ url: URL) -> Bool { native.contains(url.pathExtension.lowercased()) }

    private static func target(_ url: URL) -> URL {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = "\(url.path)|\(a?[.size] ?? 0)|\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return cache.appendingPathComponent(hash + (midi.contains(url.pathExtension.lowercased()) ? ".caf" : ".wav"))
    }

    /// Plik gotowy do grania, `nil` gdy trzeba go najpierw zdekodować, błąd gdy już się nie udało.
    public static func ready(_ url: URL) throws -> URL? {
        if let error = lock.withLock({ failures[url] }) { throw error }
        if CloudFolders.isOnlineOnly(url) { return nil }
        if isNative(url) { return url }
        let out = target(url)
        return FileManager.default.fileExists(atPath: out.path) ? out : nil
    }

    public static func playable(_ url: URL) async throws -> URL {
        if let ready = try ready(url) { return ready }
        return try await Task.detached(priority: .userInitiated) {
            if CloudFolders.isOnlineOnly(url) {
                // Błąd zapamiętujemy, inaczej odtwarzacz próbowałby w kółko.
                try? CloudFolders.download(url)
                if CloudFolders.isOnlineOnly(url) {
                    let failure = DecodeError(errorDescription: String(localized: "Nie udało się pobrać pliku z chmury."))
                    lock.withLock { failures[url] = failure }
                    throw failure
                }
                if isNative(url) { return url }
            }
            let out = target(url)
            let part = cache.appendingPathComponent("part-\(UUID().uuidString).\(out.pathExtension)")
            do {
                try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
                try convert(url, to: part)
                prune()
                try? FileManager.default.removeItem(at: out)
                try FileManager.default.moveItem(at: part, to: out)
                return out
            } catch {
                try? FileManager.default.removeItem(at: part)
                let failure = error as? DecodeError ?? DecodeError(errorDescription: error.localizedDescription)
                lock.withLock { failures[url] = failure }
                throw failure
            }
        }.value
    }

    /// Zostawia 4 ostatnie pliki (z nowym będzie 5), żeby bufor nie rósł.
    /// Świeżych (sprzed niecałej minuty) nie rusza: ktoś może je właśnie otwierać.
    private static func prune() {
        let files = (try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for old in files.filter({ !$0.lastPathComponent.hasPrefix("part-") }).sorted(by: { date($0) > date($1) }).dropFirst(4) where date(old).timeIntervalSinceNow < -60 {
            try? FileManager.default.removeItem(at: old)
        }
    }

    private static func convert(_ url: URL, to out: URL) throws {
        let ext = url.pathExtension.lowercased()
        if midi.contains(ext) { return try renderMIDI(url, to: out) }
        if tracker.contains(ext) {
            guard let tool = Tools.find("openmpt123") else {
                throw DecodeError(errorDescription: String(localized: "Muzyka trackerowa wymaga: brew install libopenmpt"))
            }
            return try run(tool, ["--quiet", "--force", "-o", out.path, "--", url.path])
        }
        guard let tool = Tools.find("ffmpeg") else {
            throw DecodeError(errorDescription: String(localized: "Ten format wymaga: brew install ffmpeg"))
        }
        // DSD dekoduje się do 352,8 kHz — niepotrzebnie dużo.
        let rate = ["dsf", "dff"].contains(ext) ? ["-ar", "88200"] : []
        try run(tool, ["-v", "error", "-nostdin", "-y", "-i", "file:" + url.path, "-vn", "-ac", "2"] + rate
                      + ["-c:a", "pcm_f32le", "-rf64", "auto", out.path])
    }

    private static func run(_ tool: URL, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw DecodeError(errorDescription: String(localized: "Nie udało się zdekodować pliku.")) }
    }

    /// MIDI gra systemowy syntezator General MIDI, renderowany do pliku.
    private static func renderMIDI(_ url: URL, to out: URL) throws {
        var data = try Data(contentsOf: url)
        // .rmi to MIDI opakowane w RIFF.
        guard let start = data.range(of: Data("MThd".utf8))?.lowerBound else {
            throw DecodeError(errorDescription: String(localized: "To nie jest plik MIDI."))
        }
        data = data.subdata(in: start..<data.endIndex)
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        let synth = AVAudioUnitMIDIInstrument(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_DLSSynth,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        engine.attach(synth)
        engine.connect(synth, to: engine.mainMixerNode, format: format)
        let sequencer = AVAudioSequencer(audioEngine: engine)
        try sequencer.load(from: data, options: [])
        for track in sequencer.tracks { track.destinationAudioUnit = synth }
        let seconds = min((sequencer.tracks.map(\.lengthInSeconds).max() ?? 0) + 2, 3600)
        try engine.start()
        sequencer.prepareToPlay()
        try sequencer.start()
        defer { sequencer.stop(); engine.stop() }
        let file = try AVAudioFile(forWriting: out, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        let total = AVAudioFramePosition(seconds * 44100)
        while engine.manualRenderingSampleTime < total {
            let frames = AVAudioFrameCount(min(total - engine.manualRenderingSampleTime, 4096))
            guard try engine.renderOffline(frames, to: buffer) == .success else {
                throw DecodeError(errorDescription: String(localized: "Nie udało się zagrać MIDI."))
            }
            try file.write(from: buffer)
        }
    }
}
