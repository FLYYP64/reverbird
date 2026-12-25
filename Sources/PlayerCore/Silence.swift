import AVFoundation

enum Silence {
    /// Zakres ramek bez ciszy na początku i końcu (próg −60 dB, szuka najwyżej 60 s z każdej strony).
    static func bounds(_ file: AVAudioFile) -> Range<AVAudioFramePosition> {
        let length = file.length
        let chunk: AVAudioFramePosition = 65536
        let limit = AVAudioFramePosition(60 * file.processingFormat.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(chunk))
        else { return 0..<length }
        defer { file.framePosition = 0 }

        /// Numery głośnych ramek w kawałku zaczynającym się w `from`.
        func loud(from: AVAudioFramePosition, count: AVAudioFramePosition) -> (first: AVAudioFramePosition, last: AVAudioFramePosition)? {
            file.framePosition = from
            guard (try? file.read(into: buffer, frameCount: AVAudioFrameCount(count))) != nil,
                  let data = buffer.floatChannelData else { return nil }
            let frames = 0..<Int(buffer.frameLength)
            let channels = 0..<Int(buffer.format.channelCount)
            func audible(_ i: Int) -> Bool { channels.contains { abs(data[$0][i]) > 0.001 } }
            guard let first = frames.first(where: audible), let last = frames.reversed().first(where: audible) else { return nil }
            return (from + AVAudioFramePosition(first), from + AVAudioFramePosition(last))
        }

        var start: AVAudioFramePosition?
        var position: AVAudioFramePosition = 0
        while start == nil, position < min(length, limit) {
            start = loud(from: position, count: min(chunk, length - position))?.first
            position += chunk
        }
        var end: AVAudioFramePosition?
        var upper = length
        while end == nil, upper > max(length - limit, 0) {
            let lower = max(upper - chunk, 0)
            end = loud(from: lower, count: upper - lower).map { $0.last + 1 }
            upper = lower
        }
        let range = (start ?? 0)..<max(end ?? length, start ?? 0)
        return range.isEmpty ? 0..<length : range
    }
}
