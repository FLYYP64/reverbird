import Foundation

/// Efekty, których system nie ma: usuwanie wokalu, chorus, flanger, enhancer.
/// `process` działa na wątku audio, więc niczego nie alokuje.
public final class FXProcessor: @unchecked Sendable {
    public var chorus: Float = 0
    public var flanger: Float = 0
    public var enhancer: Float = 0
    public var removeVoice = false
    var rate: Float

    private static let size = 16384      // potęga 2; starcza na 85 ms przy 192 kHz
    private let chorusLines, flangerLines: [UnsafeMutablePointer<Float>]
    private var index = 0
    private var chorusPhase: Float = 0, flangerPhase: Float = 0
    private var bass1: Float = 0, bass2: Float = 0
    private var lowL: Float = 0, lowR: Float = 0

    public init(sampleRate: Double) {
        rate = Float(sampleRate)
        func line() -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: Self.size)
            p.initialize(repeating: 0, count: Self.size)
            return p
        }
        chorusLines = [line(), line()]
        flangerLines = [line(), line()]
    }

    deinit { (chorusLines + flangerLines).forEach { $0.deallocate() } }

    public func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int) {
        let (chorus, flanger, enhancer, removeVoice) = (self.chorus, self.flanger, self.enhancer, self.removeVoice)
        guard removeVoice || chorus > 0 || flanger > 0 || enhancer > 0 else { return }
        let bassStep = 1 - exp(-2 * Float.pi * 150 / rate)
        let trebleStep = 1 - exp(-2 * Float.pi * 3000 / rate)
        for i in 0..<count {
            var l = left[i], r = right[i]
            if removeVoice {
                // Wokal siedzi na środku: zostają boki i sam bas ze środka.
                let side = (l - r) / 2
                bass1 += bassStep * ((l + r) / 2 - bass1)
                bass2 += bassStep * (bass1 - bass2)
                l = bass2 + side
                r = bass2 - side
            }
            if chorus > 0 {
                chorusPhase += 2 * .pi * 0.9 / rate
                if chorusPhase > 2 * .pi { chorusPhase -= 2 * .pi }
                l = modulated(l, chorusLines[0], delay: 0.020 + 0.006 * sin(chorusPhase), amount: chorus)
                r = modulated(r, chorusLines[1], delay: 0.020 + 0.006 * cos(chorusPhase), amount: chorus)
            }
            if flanger > 0 {
                flangerPhase += 2 * .pi * 0.25 / rate
                if flangerPhase > 2 * .pi { flangerPhase -= 2 * .pi }
                let delay = 0.0025 + 0.002 * sin(flangerPhase)
                l = modulated(l, flangerLines[0], delay: delay, amount: flanger, feedback: 0.5 * flanger)
                r = modulated(r, flangerLines[1], delay: delay, amount: flanger, feedback: 0.5 * flanger)
            }
            if enhancer > 0 {
                // Dokłada harmoniczne z góry pasma („exciter”).
                lowL += trebleStep * (l - lowL)
                lowR += trebleStep * (r - lowR)
                l += enhancer * 0.5 * tanh(4 * (l - lowL))
                r += enhancer * 0.5 * tanh(4 * (r - lowR))
            }
            left[i] = l
            right[i] = r
            index = (index + 1) & (Self.size - 1)
        }
    }

    /// Miesza sygnał z jego kopią opóźnioną o `delay` sekund.
    private func modulated(_ x: Float, _ line: UnsafeMutablePointer<Float>, delay: Float,
                           amount: Float, feedback: Float = 0) -> Float {
        let position = Float(index + Self.size) - delay * rate
        let first = Int(position), fraction = position - Float(first)
        let a = line[first & (Self.size - 1)], b = line[(first + 1) & (Self.size - 1)]
        let delayed = a + (b - a) * fraction
        line[index] = x + delayed * feedback
        return (x + delayed * amount) / (1 + 0.6 * amount)
    }
}
