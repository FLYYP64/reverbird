import AVFoundation

/// Fragment pliku w sekundach (ścieżka CUE); `end == nil` to do końca.
public struct Segment: Equatable, Sendable {
    public var start: Double
    public var end: Double?
    public init(start: Double, end: Double? = nil) { (self.start, self.end) = (start, end) }
}

/// Dwa „talerze” (decki), żeby dało się miksować utwory, a za nimi wspólny tor:
/// efekty → korektor → wtyczki → głośność.
@MainActor
public final class AudioEngine {
    private final class Deck {
        let player = AVAudioPlayerNode()
        let mixer = AVAudioMixerNode()                 // przelicza format pliku; tu działa też balans
        let level = AVAudioUnitEQ(numberOfBands: 1)    // wyrównanie głośności
        var file: AVAudioFile?
        var range: Range<AVAudioFramePosition> = 0..<0  // to, co gramy (np. bez ciszy na brzegach)
        var offset: Double = 0          // skąd zaczyna się zaplanowany fragment
        var generation = 0              // unieważnia „koniec” po stop/seek
        var live = false                // gra, także podczas wyciszania
        var origin: AVAudioFramePosition = 0    // granice utworu w pliku (CUE)
        var limit: AVAudioFramePosition = 0
        var next: AVAudioFramePosition?         // koniec dopiętego następnego fragmentu
        var rewinding = false           // wycisza się po „stop”
        var ramp: Task<Void, Never>?

        var sampleRate: Double { file?.processingFormat.sampleRate ?? 44100 }
        var start: Double { Double(range.lowerBound) / sampleRate }
        var end: Double { Double(range.upperBound) / sampleRate }
        var zero: Double { Double(origin) / sampleRate }
        var length: Double { Double(limit - origin) / sampleRate }

        var position: Double {
            guard live, let last = player.lastRenderTime, let time = player.playerTime(forNodeTime: last)
            else { return offset }
            return min(offset + max(Double(time.sampleTime) / time.sampleRate, 0), end)
        }

        func halt() {
            generation += 1
            live = false
            rewinding = false
            next = nil
            ramp?.cancel()
            ramp = nil
            player.stop()
        }
    }

    public private(set) var isLive = false   // gra strumień, a nie plik
    public var onFinish: () -> Void = {}
    public var onContinue: () -> Void = {}   // zaczął się dopięty fragment
    public var onLevels: ([Float]) -> Void = { _ in }
    public private(set) var isPlaying = false
    public private(set) var duration: Double = 0
    public private(set) var info = ""
    /// Długość wyciszania przy starcie, pauzie i stopie (0 = od razu).
    public var fade: Double = 0

    private let engine = AVAudioEngine()
    private let decks = [Deck(), Deck()]
    private var active = 0
    private var deck: Deck { decks[active] }
    private var other: Deck { decks[1 - active] }
    private let bus = AVAudioMixerNode()
    private let fx: AVAudioUnitEffect
    private let timePitch = AVAudioUnitTimePitch()
    private let varispeed = AVAudioUnitVarispeed()
    private let echo = AVAudioUnitDelay()
    private let reverb = AVAudioUnitReverb()
    private let bass = AVAudioUnitEQ(numberOfBands: 1)
    private let eq = AVAudioUnitEQ(numberOfBands: EQ.frequencies.count)
    private let format: AVAudioFormat      // format całego toru za deckami
    private var plugins: [AVAudioUnit] = []

    public init() {
        FXUnit.register
        fx = AVAudioUnitEffect(audioComponentDescription: FXUnit.id)
        let chain: [AVAudioNode] = [bus, fx, timePitch, varispeed, echo, reverb, bass, eq]
        for unit in chain + decks.flatMap({ [$0.player, $0.mixer, $0.level] }) { engine.attach(unit) }
        // Od miksera decka w dół format jest stały; mikser przelicza to, co dostaje z pliku.
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        format = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 48000, channels: 2)!
        for (from, to) in zip(chain, chain.dropFirst()) { engine.connect(from, to: to, format: format) }
        engine.connect(eq, to: engine.mainMixerNode, format: format)
        for deck in decks {
            engine.connect(deck.mixer, to: deck.level, format: format)
            engine.connect(deck.level, to: bus, format: format)
        }

        reverb.loadFactoryPreset(.mediumHall)
        echo.delayTime = 0.28
        echo.feedback = 35
        echo.lowPassCutoff = 8000
        bass.bands[0].filterType = .lowShelf
        bass.bands[0].frequency = 120
        bass.bands[0].bypass = false
        apply(effects)
        for (band, frequency) in zip(eq.bands, EQ.frequencies) {
            band.filterType = .parametric
            band.frequency = frequency
            band.bandwidth = 0.5
            band.bypass = false
        }
        installTap()
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.outputChanged() }
        }
    }

    public var volume: Float {
        // Na wyjściu, żeby widmo nie malało przy ściszaniu.
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = min(max(newValue, 0), 1) }
    }

    public var balance: Float {
        get { deck.player.pan }
        set { for deck in decks { deck.player.pan = min(max(newValue, -1), 1) } }
    }

    public func setEQ(_ gains: [Float], preamp: Float, enabled: Bool) {
        for (band, gain) in zip(eq.bands, gains) { band.gain = gain }
        eq.globalGain = enabled ? preamp : 0
        eq.bypass = !enabled
    }

    /// Czy wtyczka umie pracować w formacie toru (podłączenie nieobsługiwanego wywala program).
    public func accepts(_ unit: AVAudioUnit) -> Bool {
        let au = unit.auAudioUnit
        guard au.inputBusses.count > 0, au.outputBusses.count > 0 else { return false }
        do {
            try au.inputBusses[0].setFormat(format)
            try au.outputBusses[0].setFormat(format)
            return true
        } catch { return false }
    }

    /// Wstawia wtyczki między korektor a wyjście, także w trakcie grania.
    public func setPlugins(_ units: [AVAudioUnit]) {
        guard units != plugins else { return }
        let running = engine.isRunning
        if running { engine.pause() }
        engine.disconnectNodeOutput(eq)
        for unit in plugins { engine.disconnectNodeOutput(unit) }
        for unit in plugins where !units.contains(unit) { engine.detach(unit) }
        for unit in units where !plugins.contains(unit) { engine.attach(unit) }
        plugins = units
        let chain: [AVAudioNode] = [eq] + units + [engine.mainMixerNode]
        for (from, to) in zip(chain, chain.dropFirst()) { engine.connect(from, to: to, format: format) }
        if running { try? engine.start() }
    }

    /// Wtyczki w kolejności, w jakiej faktycznie płynie przez nie dźwięk.
    var pluginPath: [AVAudioUnit] {
        var path: [AVAudioUnit] = [], node: AVAudioNode = eq
        while let next = engine.outputConnectionPoints(for: node, outputBus: 0).first?.node as? AVAudioUnit {
            path.append(next)
            node = next
        }
        return path
    }

    /// Poprawka głośności bieżącego utworu w dB.
    public var gain: Float {
        get { deck.level.globalGain }
        set { deck.level.globalGain = newValue }
    }

    public var effects = Effects() {
        didSet { apply(effects) }
    }

    /// Ile sekund utworu mija w sekundę zegara.
    public var rate: Double { Double(effects.tempo * effects.speed) }

    /// Granice tego, co faktycznie gra (bez ciszy), w sekundach utworu.
    public var start: Double { deck.start - deck.zero }
    public var end: Double { deck.end - deck.zero }

    public var position: Double {
        if isLive {
            guard let last = deck.player.lastRenderTime, let time = deck.player.playerTime(forNodeTime: last) else { return 0 }
            return max(Double(time.sampleTime) / time.sampleRate, 0)
        }
        return max((deck.rewinding ? deck.start : deck.position) - deck.zero, 0)
    }
    public var isExtended: Bool { deck.next != nil }

    /// Dopina fragment tuż za bieżącym, żeby ścieżki CUE grały bez przerwy.
    public func extend(to end: Double?) -> Bool {
        guard isPlaying, deck.live, deck.next == nil, deck.range.upperBound == deck.limit,
              let file = deck.file else { return false }
        let last = end.map { min(AVAudioFramePosition(($0 * deck.sampleRate).rounded()), file.length) } ?? file.length
        guard last > deck.limit else { return false }
        append(deck, from: deck.limit, to: last)
        deck.next = last
        return true
    }

    private func apply(_ effects: Effects) {
        if let processor = (fx.auAudioUnit as? FXUnit)?.processor {
            processor.chorus = effects.chorus
            processor.flanger = effects.flanger
            processor.enhancer = effects.enhancer
            processor.removeVoice = effects.removeVoice
        }
        timePitch.rate = effects.tempo
        timePitch.pitch = effects.pitch * 100   // w centach
        timePitch.bypass = effects.tempo == 1 && effects.pitch == 0
        varispeed.rate = effects.speed
        varispeed.bypass = effects.speed == 1
        echo.wetDryMix = effects.echo * 50
        echo.bypass = effects.echo == 0
        reverb.wetDryMix = effects.reverb * 50
        reverb.bypass = effects.reverb == 0
        bass.bands[0].gain = effects.bass
        bass.bypass = effects.bass == 0
    }

    /// `source` to oryginalny plik, gdy `url` jest jego zdekodowaną kopią.
    public func load(_ url: URL, source: URL? = nil, gain: Float = 0, trim: Bool = false, segment: Segment? = nil) throws {
        let file = try open(url)
        stopNow()
        prepare(deck, file, source: source ?? url, gain: gain, trim: trim, segment: segment)
    }

    /// Zaczyna następny utwór na drugim decku, a bieżący wycisza.
    public func crossfade(to url: URL, source: URL? = nil, gain: Float = 0, trim: Bool = false,
                          segment: Segment? = nil, seconds: Double) throws {
        guard isPlaying else {
            try load(url, source: source, gain: gain, trim: trim, segment: segment)
            return try play()
        }
        let file = try open(url)      // najpierw otwarcie: zepsuty plik nie przerywa grania
        let old = deck
        other.halt()
        prepare(other, file, source: source ?? url, gain: gain, trim: trim, segment: segment)
        active = 1 - active
        schedule(deck)
        deck.player.volume = 0
        deck.player.play()
        deck.live = true
        ramp(deck, to: 1, over: seconds)
        ramp(old, to: 0, over: seconds) {
            old.halt()
            old.file = nil
        }
    }

    /// Przełącza w tryb radia: bufory dokłada `enqueue`.
    public func startLive(info: String) throws {
        stopNow()
        deck.file = nil
        engine.connect(deck.player, to: deck.mixer, format: RadioStream.format)
        deck.level.globalGain = 0
        if !engine.isRunning { try engine.start() }
        deck.player.volume = 1
        deck.player.play()
        isLive = true
        isPlaying = true
        duration = 0
        self.info = info
    }

    public func enqueue(_ buffer: AVAudioPCMBuffer, done: @escaping @Sendable () -> Void) {
        guard isLive else { return done() }
        deck.player.scheduleBuffer(buffer, completionHandler: done)
    }

    public func play() throws {
        guard deck.file != nil, !isPlaying else { return }
        if !engine.isRunning { try engine.start() }
        if deck.rewinding {                 // „play” w trakcie wyciszania po „stop”
            deck.halt()
            deck.offset = deck.start
        }
        if !deck.live {
            schedule(deck)
            deck.player.volume = fade > 0 ? 0 : 1
            deck.player.play()
            deck.live = true
        }
        isPlaying = true
        ramp(deck, to: 1, over: fade)
    }

    public func pause() {
        if isLive { return stop() }         // na żywo nie ma pauzy
        guard isPlaying else { return }
        other.halt()                        // koniec miksowania
        isPlaying = false
        let deck = deck
        ramp(deck, to: 0, over: fade) { [weak self] in
            deck.offset = deck.position
            deck.halt()
            self?.engine.pause()
        }
    }

    public func stop() {
        if isLive { return stopNow() }
        other.halt()
        let deck = deck
        guard isPlaying, fade > 0 else { return stopNow() }
        isPlaying = false
        deck.rewinding = true
        ramp(deck, to: 0, over: fade) {
            deck.halt()
            deck.offset = deck.start
        }
    }

    public func seek(to seconds: Double) {
        guard !isLive else { return }
        let resume = isPlaying
        other.halt()
        deck.halt()
        isPlaying = false
        deck.offset = min(max(deck.zero + seconds, deck.zero), max(deck.end - 0.05, deck.zero))
        if resume { try? play() }
    }

    private func stopNow() {
        for deck in decks {
            deck.halt()
            deck.offset = deck.start
        }
        isPlaying = false
        isLive = false
    }

    private func open(_ url: URL) throws -> AVAudioFile {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0 else { throw DecodeError(errorDescription: String(localized: "Pusty plik: \(url.lastPathComponent)")) }
        return file
    }

    private func prepare(_ deck: Deck, _ file: AVAudioFile, source: URL, gain: Float, trim: Bool, segment: Segment?) {
        deck.file = file
        func frame(_ seconds: Double) -> AVAudioFramePosition {
            min(max(AVAudioFramePosition((seconds * file.processingFormat.sampleRate).rounded()), 0), file.length)
        }
        deck.origin = segment.map { min(frame($0.start), file.length - 1) } ?? 0
        deck.limit = max(segment?.end.map(frame) ?? file.length, deck.origin + 1)
        // Ścieżek CUE nie przycinamy: to zwykle jedno ciągłe nagranie.
        deck.range = trim && segment == nil ? Silence.bounds(file) : deck.origin..<deck.limit
        deck.offset = deck.start
        deck.level.globalGain = gain
        let format = file.processingFormat
        engine.connect(deck.player, to: deck.mixer, format: format)
        duration = deck.length
        let whole = Double(file.length) / format.sampleRate
        let bytes = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let kbps = whole > 0 ? Int(Double(bytes) * 8 / whole / 1000) : 0
        info = "\(source.pathExtension.uppercased()) · \(String(format: "%g", file.fileFormat.sampleRate / 1000)) kHz · \(kbps) kb/s · \(format.channelCount == 1 ? "mono" : "stereo")"
    }

    private func schedule(_ deck: Deck) {
        guard deck.file != nil else { return }
        var first = AVAudioFramePosition((deck.offset * deck.sampleRate).rounded())
        if first >= deck.range.upperBound {
            first = deck.range.lowerBound
            deck.offset = deck.start
        }
        deck.generation += 1
        append(deck, from: first, to: deck.range.upperBound)
    }

    private func append(_ deck: Deck, from: AVAudioFramePosition, to: AVAudioFramePosition) {
        guard let file = deck.file else { return }
        let mine = deck.generation
        let index = deck === decks[0] ? 0 : 1
        deck.player.scheduleSegment(file, startingFrame: from, frameCount: AVAudioFrameCount(to - from),
                                    at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { self?.finished(index, mine) }
        }
    }

    /// Płynnie zmienia głośność decka (krzywa stałej mocy), potem woła `done`.
    private func ramp(_ deck: Deck, to target: Float, over seconds: Double, then done: (@MainActor () -> Void)? = nil) {
        deck.ramp?.cancel()
        let from = deck.player.volume
        guard seconds > 0, from != target else {
            deck.player.volume = target
            done?()
            return
        }
        deck.ramp = Task {
            let began = ContinuousClock.now
            var t: Float = 0
            while t < 1 {
                try? await Task.sleep(for: .milliseconds(15))
                if Task.isCancelled { return }
                t = min(Float((ContinuousClock.now - began) / .seconds(seconds)), 1)
                let shape = target > from ? sin(t * .pi / 2) : 1 - cos(t * .pi / 2)
                deck.player.volume = from + (target - from) * shape
            }
            done?()
        }
    }

    private func finished(_ index: Int, _ scheduled: Int) {
        let finishedDeck = decks[index]
        guard scheduled == finishedDeck.generation, finishedDeck.live else { return }
        if let next = finishedDeck.next {       // skończył się pierwszy z dwóch dopiętych fragmentów
            finishedDeck.next = nil
            finishedDeck.origin = finishedDeck.limit
            finishedDeck.limit = next
            finishedDeck.range = finishedDeck.origin..<next
            if index == active {
                duration = finishedDeck.length
                onContinue()
            }
            return
        }
        finishedDeck.halt()
        finishedDeck.offset = finishedDeck.start
        guard index == active, isPlaying else { return }
        isPlaying = false
        onFinish()
    }

    /// Np. podłączenie słuchawek: system zatrzymuje silnik, więc wznawiamy od tego samego miejsca.
    func outputChanged() {
        if isLive {                          // bufory radia czekają w graczu — tylko wznawiamy
            if !engine.isRunning { try? engine.start() }
            deck.player.play()
            return
        }
        let resume = isPlaying
        if resume || deck.live { deck.offset = position }
        other.halt()
        deck.halt()
        isPlaying = false
        if resume { try? play() }
    }

    private func installTap() {
        Self.tap(eq) { [weak self] levels in self?.onLevels(levels) }
    }

    private nonisolated static func tap(_ node: AVAudioNode, _ deliver: @escaping @MainActor ([Float]) -> Void) {
        let spectrum = Spectrum(size: 2048, bars: 32)
        node.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            guard let data = buffer.floatChannelData, buffer.frameLength >= 2048 else { return }
            let samples = Array(UnsafeBufferPointer(start: data[0], count: 2048))
            let levels = spectrum.levels(samples, sampleRate: buffer.format.sampleRate)
            DispatchQueue.main.async { MainActor.assumeIsolated { deliver(levels) } }
        }
    }
}
