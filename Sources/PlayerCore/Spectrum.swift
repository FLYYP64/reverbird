import Accelerate

/// Zamienia próbki na słupki widma (0…1), rozłożone logarytmicznie od 40 Hz do 16 kHz.
public final class Spectrum {
    private let size: Int
    private let bars: Int
    private let window: [Float]
    private let fft: vDSP.FFT<DSPSplitComplex>

    public init(size: Int, bars: Int) {
        self.size = size
        self.bars = bars
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        fft = vDSP.FFT(log2n: vDSP_Length(size.trailingZeroBitCount), radix: .radix2, ofType: DSPSplitComplex.self)!
    }

    public func levels(_ samples: [Float], sampleRate: Double) -> [Float] {
        guard samples.count >= size else { return [Float](repeating: 0, count: bars) }
        let input = vDSP.multiply(samples[0..<size], window)
        let half = size / 2
        var real = [Float](repeating: 0, count: half), imag = real, mags = real
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                input.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                fft.forward(input: split, output: &split)
                vDSP.absolute(split, result: &mags)
            }
        }
        let low = 40.0, high = 16000.0
        return (0..<bars).map { bar in
            func bin(_ n: Int) -> Int { Int(low * pow(high / low, Double(n) / Double(bars)) / sampleRate * Double(size)) }
            let from = min(max(bin(bar), 1), half - 1)
            let to = min(max(bin(bar + 1), from + 1), half)
            let peak = mags[from..<to].max()! / Float(half)
            let db = 20 * log10(max(peak, 1e-9))
            return min(max((db + 60) / 60, 0), 1)
        }
    }
}
