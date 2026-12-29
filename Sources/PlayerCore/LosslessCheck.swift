import Accelerate
import Foundation

/// Czy plik bezstratny nie powstał ze stratnego. Kodery MP3, AAC i Opus obcinają najwyższe tony równo
/// jak nożem, a po zamianie na FLAC to cięcie zostaje; w zwykłych nagraniach góra zanika stopniowo.
public struct LosslessCheck: Codable, Equatable, Sendable {
    public enum Verdict: String, Codable, Sendable {
        case clean          // bez śladów kodera stratnego
        case uncertain      // cięcie ok. 20 kHz: MP3 320, Opus albo tak zrobiony oryginał
        case suspect        // cięcie niżej, niż zostawia je studio
        case unknown        // za mało wysokich tonów, żeby coś powiedzieć
    }
    public var verdict: Verdict
    public var cutoff: Double?      // Hz, miejsce cięcia

    static let size = 4096, band = 200.0       // próbek w ramce, Hz w paśmie

    /// `nil`, gdy plik i tak jest stratny.
    public static func run(_ track: Track) async throws -> LosslessCheck? {
        try await Task.detached(priority: .utility) {
            guard let tool = Tools.find("ffmpeg"), let probe = Tools.find("ffprobe") else {
                throw DecodeError(errorDescription: String(localized: "Potrzebny FFmpeg: brew install ffmpeg"))
            }
            let failure = DecodeError(errorDescription: String(localized: "Nie udało się zdekodować pliku."))
            let json = try output(probe, ["-v", "error", "-select_streams", "a:0", "-of", "json", "-show_entries",
                                          "stream=codec_name,sample_rate:format=duration", "file:" + track.url.path])
            guard let info = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
                  let stream = (info["streams"] as? [[String: Any]])?.first, let codec = stream["codec_name"] as? String,
                  let rate = Double(stream["sample_rate"] as? String ?? "") else { throw failure }
            guard lossless.contains(codec) || codec.hasPrefix("pcm_") else { return nil }
            let whole = Double((info["format"] as? [String: Any])?["duration"] as? String ?? "") ?? 0
            let start = track.start ?? 0, length = max((track.end ?? whole) - start, 0)

            // Kilka fragmentów z całego utworu: samo ciche intro nic by nie powiedziało.
            let count = length > 60 ? 6 : 1, piece = length > 60 ? 8.0 : max(length, 1)
            var frames: [[Float]] = []
            for n in 0..<count {
                let at = start + (length - piece) * (Double(n) + 0.5) / Double(count) * (count > 1 ? 1 : 0)
                let data = try output(tool, ["-v", "error", "-nostdin", "-ss", String(at), "-t", String(piece), "-i", "file:" + track.url.path,
                                             "-map", "0:a:0", "-af", "pan=mono|c0=c0", "-f", "f32le", "-"])
                frames += bands(data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }, rate: rate)
            }
            guard !frames.isEmpty else { throw failure }
            return judge(profile(frames))
        }.value
    }

    private static let lossless: Set<String> = ["flac", "alac", "ape", "wavpack", "tta", "tak", "wmalossless", "mlp", "truehd", "shorten"]

    /// Energia pasm (po 200 Hz) w kolejnych ramkach, do 24 kHz.
    static func bands(_ samples: [Float], rate: Double) -> [[Float]] {
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        let fft = vDSP.FFT(log2n: vDSP_Length(size.trailingZeroBitCount), radix: .radix2, ofType: DSPSplitComplex.self)!
        let half = size / 2, width = rate / Double(size)
        let count = Int(min(rate / 2, 24000) / band)
        var real = [Float](repeating: 0, count: half), imag = real, power = real
        return stride(from: 0, through: samples.count - size, by: size).map { offset in
            let input = vDSP.multiply(samples[offset..<offset + size], window)
            real.withUnsafeMutableBufferPointer { r in
                imag.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    input.withUnsafeBytes {
                        vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                    }
                    fft.forward(input: split, output: &split)
                    vDSP.squareMagnitudes(split, result: &power)
                }
            }
            return (0..<count).map { n in
                let from = Int(Double(n) * band / width), to = min(max(Int(Double(n + 1) * band / width), from + 1), half)
                return vDSP.mean(power[from..<to]) / Float(half * half)
            }
        }
    }

    /// Głośniejsze chwile każdego pasma w dB: to w nich góra w ogóle się odzywa.
    static func profile(_ frames: [[Float]]) -> [Float] {
        guard let count = frames.first?.count else { return [] }
        return (0..<count).map { n in
            let sorted = frames.map { $0[n] }.sorted()
            return 10 * log10(max(sorted[sorted.count * 9 / 10], 1e-15))
        }
    }

    /// Najostrzejsze cięcie, powyżej którego nic już nie wraca.
    static func cliff(_ levels: [Float]) -> (cutoff: Double, drop: Float, slope: Float)? {
        func mean(_ range: Range<Int>) -> Float { vDSP.mean(levels[range]) }
        var best: (cutoff: Double, drop: Float, slope: Float)?
        for edge in Int(10000 / band)..<max(levels.count - 4, Int(10000 / band)) {
            let below = mean(edge - 4..<edge - 1), above = levels[(edge + 2)...].max()!
            let drop = below - above
            if drop > best?.drop ?? 0 { best = (Double(edge) * band, drop, mean(edge - 10..<edge - 7) - below) }
        }
        return best
    }

    /// Progi z pomiarów: w dźwięku bez kodera spadek nie przekraczał 16 dB, po MP3 i Opus wynosił zwykle 24–69 dB.
    /// Drugi warunek odróżnia cięcie od góry, która i tak stromo opada.
    static func judge(_ levels: [Float]) -> LosslessCheck {
        guard levels.count >= Int(20000 / band) else { return LosslessCheck(verdict: .unknown) }
        if let found = cliff(levels), found.drop >= 20, found.drop - found.slope >= 12, found.cutoff <= 20800 {
            return LosslessCheck(verdict: found.cutoff < 19500 ? .suspect : .uncertain, cutoff: found.cutoff)
        }
        return LosslessCheck(verdict: levels[Int(14000 / band)..<Int(16000 / band)].max()! < -110 ? .unknown : .clean)
    }

    private static func output(_ tool: URL, _ arguments: [String]) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = tool
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }
}

extension PlayerModel {
    public func losslessCheck(_ track: Track) -> LosslessCheck? { library.stats[track.key]?.lossless }

    /// Sprawdza pliki w tle, po trzy naraz; wyniki zostają przy utworach.
    public func checkLossless(_ tracks: [Track]) {
        let tracks = tracks.filter { !$0.isStream && !CloudFolders.isOnlineOnly($0.url) }
        guard !tracks.isEmpty, !isChecking else { return }
        isChecking = true
        message = String(localized: "Sprawdzam jakość: \(0) z \(tracks.count)")
        checkTask = Task {
            var done = 0, lossy = 0, failed = 0, found: [LosslessCheck.Verdict: Int] = [:]
            await withTaskGroup(of: (Track, Result<LosslessCheck?, any Error>).self) { group in
                var pending = tracks.makeIterator()
                func addNext() {
                    guard !Task.isCancelled, let track = pending.next() else { return }
                    group.addTask {
                        do { return (track, .success(try await LosslessCheck.run(track))) } catch { return (track, .failure(error)) }
                    }
                }
                for _ in 0..<3 { addNext() }
                for await (track, result) in group {
                    done += 1
                    switch result {
                    case .success(let check?):
                        found[check.verdict, default: 0] += 1
                        var stats = stats(track)
                        stats.lossless = check
                        library.stats[track.key] = stats
                    case .success(nil): lossy += 1
                    case .failure: failed += 1
                    }
                    message = String(localized: "Sprawdzam jakość: \(done) z \(tracks.count)")
                    addNext()
                }
            }
            var parts = [String(localized: "Sprawdzono: \(done)"), String(localized: "podejrzane: \(found[.suspect] ?? 0)"),
                         String(localized: "niepewne: \(found[.uncertain] ?? 0)")]
            if lossy > 0 { parts.append(String(localized: "pominięte, bo to formaty stratne: \(lossy)")) }
            if failed > 0 { parts.append(String(localized: "błędy: \(failed)")) }
            message = parts.joined(separator: ", ")
            isChecking = false
        }
    }

    public func cancelLosslessCheck() { checkTask?.cancel() }
}
