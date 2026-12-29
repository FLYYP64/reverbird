import AVFoundation
import Combine
import Foundation

/// Rzeczy zmieniające się wiele razy na sekundę — osobno, żeby nie odświeżać całej listy.
@MainActor
public final class Meters: ObservableObject {
    @Published public var position: Double = 0
    @Published public var levels = [Float](repeating: 0, count: 32)
}

@MainActor
public final class PlayerModel: ObservableObject {
    @Published public var library: Library
    @Published public internal(set) var currentID: UUID?
    @Published public internal(set) var current: Track?
    @Published public internal(set) var isPlaying = false
    @Published public private(set) var artwork: Data?
    @Published public private(set) var info = ""
    @Published public private(set) var duration: Double = 0
    @Published public var message: String?
    @Published public var selection: Set<UUID> = []
    @Published public var search = ""
    @Published public internal(set) var queue: [Pick] = []
    @Published public internal(set) var isRecording = false
    public var recordNextStream = false     // zacznij nagrywać zaraz po połączeniu (harmonogram)
    public var recordingsFolder = PlayerModel.musicFolder("Nagrania")
    public var podcastsFolder = PlayerModel.musicFolder("Podcasty")
    public var cloudFolder = PlayerModel.musicFolder("Chmura")
    public var youTubeFolder = PlayerModel.musicFolder("YouTube")
    @Published public internal(set) var youTubeProgress: Double?   // 0…1, `nil` gdy nic się nie pobiera
    var youTubeTask: Task<Void, Never>?
    @Published public internal(set) var isChecking = false     // trwa sprawdzanie, czy pliki są naprawdę bezstratne
    var checkTask: Task<Void, Never>?
    var radio: RadioStream?
    @Published public internal(set) var sleepAt: Date?
    @Published public var stopAfterCurrent = false
    public var scrobbler = Scrobbler()
    public var onQuit: () -> Void = {}
    var alarmsChecked = Date()
    var flushing = false
    var fadeInFrom: Date?
    private var startedAt = Date()

    private static func musicFolder(_ name: String) -> URL {
        FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Reverbird/\(name)")
    }
    public let meters = Meters()
    public let media: MediaLibrary
    public var onChange: () -> Void = {}   // dla „Teraz odtwarzane”

    let engine = AudioEngine()
    var pluginUnits: [UUID: AVAudioUnit] = [:]
    var pluginTask: Task<Void, Never>?
    var trial: Set<UUID> = []      // wtyczki, które jeszcze nie zagrały bez awarii
    var trialPlayed = 0.0
    let stateFile: URL
    var order = PlayOrder()
    var playingList: UUID?
    var resumeAt: UUID?            // co dalej, gdy grający utwór usunięto
    var bag: Set<AnyCancellable> = []
    private var ticker: Task<Void, Never>?
    private var upcoming: (key: Upcoming, pick: Pick?)?   // następny utwór, przygotowany zawczasu
    private var gapless: Pick?             // dopięty do bieżącego (CUE)
    private var mixFailed: UUID?           // nie udało się zmiksować końcówki tego utworu
    private var waiting: Pick?             // trwa przerwa przed tym utworem
    private var request = UUID()           // unieważnia spóźnione dekodowanie
    private var decoding = false
    private var skipped: [String] = []
    private var loudness: [URL: Loudness] = [:]
    private var listened: Double = 0       // ile bieżącego utworu faktycznie odsłuchano
    private var counted = false
    private var lastTick = ContinuousClock.now

    /// Od czego zależy wybór następnego utworu; zmiana unieważnia przygotowany.
    private struct Upcoming: Equatable {
        let current: UUID, ids: [UUID], shuffle: Bool, repeatMode: RepeatMode, queue: [Pick]
    }

    public init(stateFile: URL) {
        self.stateFile = stateFile
        media = MediaLibrary(file: stateFile.deletingLastPathComponent().appendingPathComponent("media.json"))
        library = Library.load(from: stateFile)
        library.translateDefaultNames()
        order.shuffle = library.shuffle
        order.repeatMode = library.repeatMode
        engine.volume = library.volume
        engine.balance = library.balance
        applyEQ()
        // @Published wysyła nową wartość od razu, więc suwak działa natychmiast.
        $library.map(\.effects).removeDuplicates()
            .sink { [weak self] in self?.engine.effects = $0 }.store(in: &bag)
        $library.map(\.settings.normalization).removeDuplicates().dropFirst()
            .sink { [weak self] _ in Task { await self?.refreshGain() } }.store(in: &bag)
        $library.map(\.settings.fadeSeconds).removeDuplicates()
            .sink { [weak self] in self?.engine.fade = $0 }.store(in: &bag)
        engine.onFinish = { [weak self] in self?.trackEnded() }
        engine.onContinue = { [weak self] in self?.continued() }
        engine.onLevels = { [weak self] levels in
            guard let self, self.isPlaying else { return }
            self.meters.levels = zip(levels, self.meters.levels).map { max($0, $1 * 0.6) }
        }
        $library.dropFirst().debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.save() }.store(in: &bag)
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self else { return }
                self.tick()
            }
        }
        startPlugins()
        if library.settings.resumeOnStart { restore() }
    }

    /// Wczytuje ostatni utwór w miejscu, w którym przerwano — bez odtwarzania.
    private func restore() {
        guard let id = library.lastTrack,
              let list = library.playlists.first(where: { $0.tracks.contains { $0.id == id } }),
              let track = list.tracks.first(where: { $0.id == id }) else { return }
        playingList = list.id
        if track.isStream {
            (currentID, current) = (id, track)
            return
        }
        let position = library.lastPosition, mine = request
        func show() -> Bool {
            guard mine == request, let item = (try? ready(track)) ?? nil,
                  (try? engine.load(item.file, source: track.url, gain: item.gain,
                                    trim: library.settings.trimSilence, segment: track.segment)) != nil else { return false }
            engine.seek(to: position)
            currentID = id
            current = track
            meters.position = engine.position
            sync()
            loadArtwork(for: track)
            return true
        }
        if !show() { Task { await prepare(track); _ = show() } }
    }

    /// Co da się zagrać od ręki; `nil`, gdy najpierw trzeba dekodować albo zmierzyć głośność.
    private func ready(_ track: Track) throws -> (file: URL, gain: Float)? {
        guard !track.isStream, let file = try Decoder.ready(track.url) else { return nil }
        let mode = library.settings.normalization
        if mode == .off { return (file, 0) }
        return loudness[track.url].map { (file, $0.gain(for: mode)) }
    }

    func prepare(_ track: Track) async {
        guard !track.isStream, let file = try? await Decoder.playable(track.url),   // błąd zapamięta Decoder
              library.settings.normalization != .off, loudness[track.url] == nil else { return }
        loudness[track.url] = await Loudness.read(source: track.url, playable: file)
    }

    /// Zmiana trybu w trakcie grania działa od razu.
    private func refreshGain() async {
        guard !decoding, let track = current else { return }
        await prepare(track)
        guard !decoding, current?.id == track.id, let item = (try? ready(track)) ?? nil else { return }
        engine.gain = item.gain
        sync()
    }

    /// Ile sekund utworu mija w sekundę zegara (tempo i szybkość).
    public var rate: Double { engine.rate }

    public var playlist: Playlist { library.playlists[library.selected] }

    public func save() {
        var state = library
        state.lastTrack = currentID
        state.lastPosition = currentID == nil ? 0 : engine.position
        for i in state.plugins.indices {
            if let unit = pluginUnits[state.plugins[i].id] { state.plugins[i].state = Self.state(of: unit) }
        }
        do { try state.save(to: stateFile) }
        catch { message = String(localized: "Nie udało się zapisać playlist: \(error.localizedDescription)") }
    }

    // MARK: Odtwarzanie

    public func play(_ id: UUID) {
        let list = playlist.tracks.contains { $0.id == id } ? playlist.id : library.playlists[playingIndex].id
        start(Pick(list: list, id: id))
    }

    public func togglePlay() {
        if decoding { return }
        if let waiting { return start(waiting) }
        if let current, current.isStream, let currentID {
            if radio != nil { return stop() }
            return start(Pick(list: library.playlists[playingIndex].id, id: currentID))
        }
        if isPlaying {
            engine.pause()
        } else if current != nil {
            do { try engine.play() } catch { message = String(localized: "Nie można odtworzyć: \(error.localizedDescription)") }
        } else {
            if let pick = queue.first { return start(pick) }
            playingList = playlist.id
            guard let id = selection.first ?? order.next(after: nil, in: playingIDs, auto: false) else { return }
            return start(Pick(list: playlist.id, id: id))
        }
        sync()
    }

    public func stop() {
        stopStream()
        cancelPending()
        engine.stop()
        meters.position = 0
        sync()
    }

    /// Porzuca przygotowywanie i przerwę między utworami.
    private func cancelPending() {
        request = UUID()
        waiting = nil
        if decoding { message = nil; currentID = nil; current = nil }
        decoding = false
        skipped = []
    }

    public func next() { advance(auto: false) }

    public func previous() {
        // Jak w większości odtwarzaczy: po 3 s „wstecz” wraca na początek utworu.
        if let current, !current.isStream, engine.position - engine.start > 3 { return seek(to: engine.start) }
        let list = library.playlists[playingIndex].id
        if let id = order.previous(before: currentID, in: playingIDs) { start(Pick(list: list, id: id)) }
    }

    public func seek(to seconds: Double) {
        if waiting != nil { cancelPending() }
        engine.seek(to: seconds)
        meters.position = engine.position
        sync()
    }

    public func setVolume(_ volume: Float) {
        fadeInFrom = nil
        engine.volume = volume
        library.volume = engine.volume
    }

    public func setEQ(gains: [Float], enabled: Bool) {
        library.eqGains = gains
        library.eqEnabled = enabled
        applyEQ()
    }

    public func setPreamp(_ value: Float) {
        library.preamp = min(max(value, -12), 12)
        applyEQ()
    }

    public func setBalance(_ value: Float) {
        engine.balance = value
        library.balance = engine.balance
    }

    public func apply(_ preset: EQPreset) {
        library.preamp = preset.preamp
        setEQ(gains: preset.gains, enabled: true)
    }

    public func savePreset(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        deletePreset(name)
        library.userPresets.append(EQPreset(name: name, preamp: library.preamp, gains: library.eqGains))
    }

    public func deletePreset(_ name: String) { library.userPresets.removeAll { $0.name == name } }

    private func applyEQ() { engine.setEQ(library.eqGains, preamp: library.preamp, enabled: library.eqEnabled) }

    public func toggleShuffle() {
        order.shuffle.toggle()
        library.shuffle = order.shuffle
    }

    public func cycleRepeat() {
        order.repeatMode = switch order.repeatMode { case .off: .all; case .all: .one; case .one: .off }
        library.repeatMode = order.repeatMode
    }

    var playingIndex: Int {
        library.playlists.firstIndex { $0.id == playingList } ?? library.selected
    }
    private var playingIDs: [UUID] { library.playlists[playingIndex].tracks.map(\.id) }

    func track(_ pick: Pick) -> Track? {
        library.playlists.first { $0.id == pick.list }?.tracks.first { $0.id == pick.id }
    }

    private func advance(auto: Bool) {
        if let next = target(auto: auto) { start(next) } else { stop() }
    }

    /// Najpierw kolejka, potem zwykły porządek playlisty.
    private func target(auto: Bool) -> Pick? {
        if let queued = queue.first(where: { track($0) != nil }) { return queued }
        order.repeatMode = library.repeatMode
        let list = library.playlists[playingIndex].id
        let ids = playingIDs
        let id: UUID?
        if let currentID, !ids.contains(currentID), !(auto && order.repeatMode == .one) {
            id = resumeAt ?? (order.repeatMode == .all || order.shuffle ? ids.first : nil)
        } else {
            id = order.next(after: currentID, in: ids, auto: auto)
        }
        return id.map { Pick(list: list, id: $0) }
    }

    /// Następny po bieżącym; liczony raz, żeby losowanie nie zmieniło zdania po przygotowaniu.
    private func queued() -> Pick? {
        guard let currentID else { return nil }
        let key = Upcoming(current: currentID, ids: playingIDs, shuffle: library.shuffle,
                           repeatMode: library.repeatMode, queue: queue)
        if let upcoming, upcoming.key == key { return upcoming.pick }
        let next = target(auto: true)
        upcoming = (key, next)
        if let next, let track = track(next) { Task { await prepare(track) } }
        return next
    }

    private func tick() {
        if !trial.isEmpty, engine.isPlaying {      // 3 s grania bez awarii = wtyczki są w porządku
            trialPlayed += 0.1
            if trialPlayed >= 3 { endPluginTrial() }
        }
        let now = ContinuousClock.now
        let passed = min((now - lastTick) / .seconds(1), 0.5)
        lastTick = now
        automationTick()
        guard isPlaying, let currentID, let current else { return }
        meters.position = engine.position
        count(passed)

        let wanted = library.settings.crossfadeSeconds
        guard !current.isStream, !stopAfterCurrent, wanted > 0 || current.end != nil else { return }
        // Krótki utwór miksujemy najwyżej przez połowę jego długości.
        let fade = min(wanted, (engine.end - engine.start) / engine.rate / 2)
        let left = (engine.end - engine.position) / engine.rate
        guard left <= fade + 10, let next = queued(), let track = track(next),
              ((try? ready(track)) ?? nil) != nil else { return }   // niegotowy: zagra po końcu
        if let end = current.end, track.url == current.url, track.start == end {
            // Dalszy ciąg tego samego nagrania: bez miksowania i bez przerwy.
            if left <= 5, !engine.isExtended, engine.extend(to: track.end) { gapless = next }
        } else if wanted > 0, mixFailed != currentID, left <= fade {
            start(next, crossfade: max(left, 0.05))
        }
    }

    /// Silnik przeszedł do dopiętej ścieżki.
    private func continued() {
        let expected = gapless
        gapless = nil
        guard let next = target(auto: true) else { return stop() }
        // Ktoś w ostatniej chwili zmienił kolejkę albo listę: wczytujemy właściwy utwór.
        guard next == expected, let track = track(next) else { return start(next) }
        adopt(next, track)
    }

    private func trackEnded() {
        if stopAfterCurrent {
            stopAfterCurrent = false
            return stop()
        }
        guard let next = queued() else { return stop() }
        let gap = library.settings.gapSeconds
        guard gap > 0, library.settings.crossfadeSeconds == 0 else { return start(next) }
        cancelPending()
        waiting = next
        sync()
        let mine = request
        Task {
            try? await Task.sleep(for: .seconds(gap))
            guard mine == request else { return }
            if track(next) != nil { start(next) } else { advance(auto: true) }
        }
    }

    /// Gra wskazaną pozycję; zepsute pliki pomija, próbując każdy najwyżej raz.
    /// Z `crossfade` miksuje z bieżącym i w razie kłopotów niczego nie przerywa.
    func start(_ pick: Pick, crossfade: Double = 0, at position: Double? = nil) {
        request = UUID()
        decoding = false
        waiting = nil
        // Stream zaczyna się dopiero po końcu bieżącego utworu — nie da się w niego wmiksować.
        if crossfade == 0 { stopStream() }
        playingList = pick.list
        order.repeatMode = library.repeatMode
        let tracks = library.playlists[playingIndex].tracks
        let list = library.playlists[playingIndex].id
        let trim = library.settings.trimSilence
        var candidate: UUID? = pick.id
        var tried: Set<UUID> = []
        var reason: String?
        while let id = candidate, tried.insert(id).inserted,
              let track = tracks.first(where: { $0.id == id }) {
            if track.isStream {
                if crossfade > 0 { break }
                skipped = []
                return startStream(track, pick: Pick(list: list, id: id))
            }
            do {
                guard let item = try ready(track) else {
                    if crossfade > 0 { break }
                    return prepareThenStart(track, list: list, at: position)
                }
                if crossfade > 0 {
                    try engine.crossfade(to: item.file, source: track.url, gain: item.gain, trim: trim,
                                         segment: track.segment, seconds: crossfade)
                } else {
                    try engine.load(item.file, source: track.url, gain: item.gain, trim: trim, segment: track.segment)
                    if let position { engine.seek(to: position) }
                    try engine.play()
                }
                message = skipped.isEmpty ? nil : String(localized: "Pominięto: \(skipped.joined(separator: ", "))")
                skipped = []
                adopt(Pick(list: list, id: id), track)
                return
            } catch {
                if let decode = error as? DecodeError { reason = decode.errorDescription }
                skipped.append(track.url.lastPathComponent)
                dequeue(Pick(list: list, id: id))
                candidate = order.next(after: id, in: tracks.map(\.id), auto: false)
            }
        }
        if crossfade > 0 {
            mixFailed = currentID
            skipped = []
            return
        }
        engine.stop()
        currentID = nil
        current = nil
        message = skipped.isEmpty ? nil : reason ?? String(localized: "Nie można odtworzyć: \(skipped.joined(separator: ", "))")
        skipped = []
        sync()
    }

    /// Utwór gra — uaktualniamy wszystko, co o nim mówi.
    func adopt(_ pick: Pick, _ track: Track) {
        playingList = pick.list
        currentID = pick.id
        current = track
        dequeue(pick)
        resumeAt = nil
        upcoming = nil
        gapless = nil
        mixFailed = nil
        listened = 0
        counted = false
        startedAt = Date()
        meters.position = engine.position
        artwork = nil
        sync()
        loadArtwork(for: track)
    }

    private func dequeue(_ pick: Pick) {
        if let i = queue.firstIndex(of: pick) { queue.remove(at: i) }
    }

    /// Odsłuch liczy się po połowie utworu (najwyżej po 4 minutach).
    private func count(_ seconds: Double) {
        guard !counted, let current, !current.isStream else { return }
        listened += seconds
        guard duration > 0, listened >= min((engine.end - engine.start) / engine.rate / 2, 240) else { return }
        counted = true
        var stats = stats(current)
        stats.playCount += 1
        stats.lastPlayed = Date()
        library.stats[current.key] = stats
        if let listen = Listen(track: current, started: startedAt), !scrobbler.active.isEmpty {
            Task {
                await flushScrobbles()
                await submit(listen)
            }
        }
    }

    /// Dekoduje lub mierzy w tle i wraca do `start`.
    private func prepareThenStart(_ track: Track, list: UUID, at position: Double?) {
        engine.stop()
        decoding = true
        currentID = track.id
        current = track
        artwork = nil
        meters.position = 0
        message = String(localized: "Przygotowuję: \(track.url.lastPathComponent)…")
        sync()
        let mine = request
        Task {
            await prepare(track)
            if mine == request { start(Pick(list: list, id: track.id), at: position) }
        }
    }

    func sync() {
        isPlaying = engine.isPlaying
        let gain = engine.gain == 0 ? "" : String(format: " · %+.1f dB", locale: .current, engine.gain)
        info = current == nil ? "" : engine.info + gain
        duration = current == nil ? 0 : engine.duration
        if !isPlaying { meters.levels = meters.levels.map { _ in 0 } }
        onChange()
    }

    private func loadArtwork(for track: Track) {
        guard !track.isStream else { return }
        Task {
            let data = await Metadata.read(track.url).artwork
            guard currentID == track.id else { return }
            artwork = data
            onChange()
        }
    }

    // MARK: Playlisty

    public func add(_ urls: [URL]) {
        let found = AudioFiles.tracks(urls)
        guard !found.isEmpty else {
            message = String(localized: "Nie znaleziono plików audio.")
            return
        }
        let before = playlist.tracks.count
        var seen = Set(playlist.tracks.map(\.key))
        let fresh = library.settings.skipDuplicates ? found.filter { seen.insert($0.key).inserted } : found
        append(fresh)
        let added = Array(playlist.tracks[before...])
        if library.settings.autoPlayAdded, !isPlaying, let first = added.first { play(first.id) }
        readTags(added)
    }

    /// Uzupełnia w tle opisy świeżo dodanych utworów.
    func readTags(_ tracks: [Track]) {
        Task {
            for track in tracks where !track.isStream {
                apply(await Metadata.read(track.url, artwork: false), to: track.id)
            }
        }
    }

    func append(_ tracks: [Track]) {
        library.playlists[library.selected].add(tracks)
        let now = Date()
        for track in tracks where library.stats[track.key]?.added == nil {
            var stats = stats(track)
            stats.added = now
            library.stats[track.key] = stats
        }
    }

    private func apply(_ meta: Metadata, to id: UUID) {
        for p in library.playlists.indices {
            guard let i = library.playlists[p].tracks.firstIndex(where: { $0.id == id }) else { continue }
            let track = meta.fill(library.playlists[p].tracks[i])
            library.playlists[p].tracks[i] = track
            if id == currentID { current = track; onChange() }
            return
        }
    }

    public func remove(_ ids: Set<UUID>) {
        if let currentID, ids.contains(currentID), library.playlists[playingIndex].id == playlist.id {
            resumeAt = playlist.survivor(after: currentID, removing: ids)
        } else if let next = resumeAt, ids.contains(next) {
            resumeAt = playlist.survivor(after: next, removing: ids)
        }
        queue.removeAll { $0.list == playlist.id && ids.contains($0.id) }
        library.playlists[library.selected].tracks.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }

    public func move(from: IndexSet, to: Int) {
        var tracks = playlist.tracks
        let moved = from.map { tracks[$0] }
        for i in from.reversed() { tracks.remove(at: i) }
        tracks.insert(contentsOf: moved, at: to - from.filter { $0 < to }.count)
        library.playlists[library.selected].tracks = tracks
    }

    public func sort(by key: SortKey) { library.playlists[library.selected].sort(by: key) }

    public func select(_ index: Int) {
        library.selected = index
        selection = []
        search = ""
    }

    public func newPlaylist() {
        library.playlists.append(Playlist(name: String(localized: "Lista \(library.playlists.count + 1)")))
        select(library.playlists.count - 1)
    }

    public func rename(_ index: Int, to name: String) {
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { library.playlists[index].name = name }
    }

    public func delete(_ index: Int) {
        guard library.playlists.count > 1 else { return }
        if library.playlists[index].id == playingList {
            stop()
            stopStream()
            currentID = nil
            current = nil
            sync()
        }
        queue.removeAll { $0.list == library.playlists[index].id }
        let selected = playlist.id
        library.playlists.remove(at: index)
        select(library.playlists.firstIndex { $0.id == selected } ?? min(index, library.playlists.count - 1))
    }
}
