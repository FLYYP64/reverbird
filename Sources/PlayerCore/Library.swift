import Foundation

public enum AudioFiles {
    public static var extensions: Set<String> { Decoder.extensions }

    /// Pliki audio spośród podanych plików i folderów (foldery rekurencyjnie).
    public static func collect(_ urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
            guard isDir.boolValue else { return isAudio(url) ? [url] : [] }
            let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants])
            return (items?.allObjects as? [URL] ?? []).filter(isAudio)
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
    }

    private static func isAudio(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    /// Jak `collect`, ale rozwija arkusze CUE: ich ścieżki zastępują duży plik.
    public static func tracks(_ urls: [URL]) -> [Track] {
        urls.flatMap { url -> [Track] in
            func isCue(_ u: URL) -> Bool { u.pathExtension.lowercased() == "cue" }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
            guard isDir.boolValue else { return isCue(url) ? CueSheet.tracks(in: url) : collect([url]).map(Track.init) }
            let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants])
            let cued = (items?.allObjects as? [URL] ?? []).filter(isCue)
                .sorted { $0.path < $1.path }.flatMap(CueSheet.tracks)
            let used = Set(cued.map(\.url.path))
            var seen: Set<String> = []
            return (collect([url]).filter { !used.contains($0.path) }.map(Track.init)
                    + cued.filter { seen.insert($0.key).inserted })
                .sorted {
                    $0.url.path == $1.url.path ? ($0.start ?? 0) < ($1.start ?? 0)
                        : $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
                }
        }
    }
}

/// Opcje z okna ustawień.
public struct Settings: Codable, Equatable, Sendable {
    public var skin = "dark"
    public var accent = ""            // puste = kolor skórki, inaczej RRGGBB
    public var showSpectrum = true
    public var quitOnWindowClose = false
    public var resumeOnStart = false
    public var autoPlayAdded = false
    public var seekStep = 5
    public var globalHotkeys = false
    public var skipDuplicates = false
    public var showNumbers = true
    public var twoLineRows = false
    public var normalization = Normalization.off
    public var fadeSeconds: Double = 0       // przy starcie, pauzie i stopie
    public var crossfadeSeconds: Double = 0  // miksowanie utworów
    public var gapSeconds: Double = 0        // przerwa między utworami
    public var trimSilence = false
    public var youTubeFormat = YouTube.Format.mp3
    public var youTubeBrowser = ""   // YouTube.Browser; puste = pobieranie bez logowania

    public init() {}

    public init(from decoder: any Swift.Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        read(.skin, &skin); read(.accent, &accent); read(.showSpectrum, &showSpectrum); read(.quitOnWindowClose, &quitOnWindowClose)
        read(.resumeOnStart, &resumeOnStart); read(.autoPlayAdded, &autoPlayAdded); read(.seekStep, &seekStep); read(.globalHotkeys, &globalHotkeys)
        read(.skipDuplicates, &skipDuplicates); read(.showNumbers, &showNumbers); read(.twoLineRows, &twoLineRows)
        read(.normalization, &normalization); read(.fadeSeconds, &fadeSeconds)
        read(.crossfadeSeconds, &crossfadeSeconds); read(.gapSeconds, &gapSeconds); read(.trimSilence, &trimSilence)
        read(.youTubeFormat, &youTubeFormat); read(.youTubeBrowser, &youTubeBrowser)
    }
}

/// Wszystko, co przetrwa zamknięcie aplikacji.
public struct Library: Codable, Equatable, Sendable {
    public var playlists = [Playlist(name: String(localized: "Domyślna"))]
    public var selected = 0
    public var volume: Float = 0.8
    public var shuffle = false
    public var repeatMode = RepeatMode.off
    public var eqEnabled = true
    public var eqGains = [Float](repeating: 0, count: EQ.frequencies.count)
    public var preamp: Float = 0
    public var balance: Float = 0
    public var userPresets: [EQPreset] = []
    public var settings = Settings()
    public var plugins: [Plugin] = []                // efekty Audio Unit, w kolejności toru
    public var effects = Effects()
    public var lastTrack: UUID?
    public var lastPosition: Double = 0
    public var stats: [String: TrackStats] = [:]     // klucz: Track.key
    public var bookmarks: [Bookmark] = []
    public var folders: [URL] = []                    // foldery biblioteki
    public var smart: [SmartPlaylist] = SmartPlaylist.builtIn
    public var stations: [Station] = Station.builtIn
    public var podcasts: [Podcast] = []
    public var alarms: [Alarm] = []
    public var servers: [CloudServer] = []            // WebDAV; hasła w pęku kluczy
    public var scrobbles: [Listen] = []               // czekają na wysłanie

    public init() {}

    /// Brakujące pola (starsza wersja pliku) dostają wartości domyślne.
    public init(from decoder: any Swift.Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playlists = try c.decode([Playlist].self, forKey: .playlists)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        read(.selected, &selected); read(.volume, &volume); read(.shuffle, &shuffle); read(.repeatMode, &repeatMode)
        read(.eqEnabled, &eqEnabled); read(.eqGains, &eqGains); read(.preamp, &preamp); read(.balance, &balance); read(.plugins, &plugins)
        read(.userPresets, &userPresets); read(.settings, &settings); read(.lastPosition, &lastPosition)
        read(.effects, &effects)
        read(.stats, &stats); read(.bookmarks, &bookmarks); read(.folders, &folders); read(.smart, &smart); read(.stations, &stations); read(.podcasts, &podcasts); read(.alarms, &alarms); read(.servers, &servers); read(.scrobbles, &scrobbles)
        lastTrack = try? c.decode(UUID.self, forKey: .lastTrack)
        eqGains = EQ.resample(eqGains)
    }

    public static func load(from file: URL) -> Library {
        guard let data = try? Data(contentsOf: file) else { return Library() }
        if var lib = try? JSONDecoder().decode(Library.self, from: data), !lib.playlists.isEmpty {
            lib.selected = min(max(lib.selected, 0), lib.playlists.count - 1)
            return lib
        }
        // Nie nadpisujemy po cichu uszkodzonego pliku: zostaje kopia.
        let backup = file.appendingPathExtension("bak")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: file, to: backup)
        return Library()
    }

    public func save(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

public struct EQPreset: Codable, Equatable, Sendable {
    public var name: String
    public var preamp: Float
    public var gains: [Float]
}

public enum EQ {
    public static let frequencies: [Float] = [31, 44, 63, 88, 125, 180, 250, 355, 500, 710,
                                              1000, 1400, 2000, 2800, 4000, 5600, 8000, 11300, 16000, 20000]

    /// Rozciąga krzywą o innej liczbie pasm (np. stare 10) na obecne 20.
    static func resample(_ gains: [Float]) -> [Float] {
        let n = frequencies.count
        if gains.count == n { return gains }
        guard gains.count > 1 else { return [Float](repeating: 0, count: n) }
        return (0..<n).map { i in
            let x = Float(i) / Float(n - 1) * Float(gains.count - 1)
            let low = min(Int(x), gains.count - 2)
            return gains[low] + (gains[low + 1] - gains[low]) * (x - Float(low))
        }
    }

    public static let presets: [EQPreset] = [
        ("Płaski",  [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ("Rock",    [5, 4, 2, -1, -2, 0, 2, 4, 5, 5]),
        ("Pop",     [-1, 1, 3, 4, 3, 1, 0, -1, -1, -1]),
        ("Bas",     [8, 7, 5, 3, 1, 0, 0, 0, 0, 0]),
        ("Góra",    [0, 0, 0, 0, 0, 1, 3, 5, 6, 7]),
        ("Wokal",   [-3, -2, -1, 1, 4, 4, 3, 2, 0, -1]),
        ("Klasyka", [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
        ("Jazz",    [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]),
        ("Elektro", [6, 5, 1, 0, -2, 1, 1, 2, 5, 6]),
        ("Taniec",  [6, 7, 4, 0, -1, -2, 0, 2, 4, 3]),
    ].map { name, gains -> EQPreset in
        let values = resample(gains.map(Float.init))
        return EQPreset(name: name, preamp: -max(values.max() ?? 0, 0) / 2, gains: values)
    }
}

extension Library {
    /// Plik stanu w Application Support. Dane zapisane pod dawną nazwą programu są raz kopiowane (oryginał zostaje).
    public static func stateFile(in support: URL) -> URL {
        let folder = support.appendingPathComponent("Reverbird")
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.copyItem(at: support.appendingPathComponent("Odtwarzacz"), to: folder)
        }
        return folder.appendingPathComponent("library.json")
    }
}

extension Library {
    /// Nazwy nadane przez program są zapisane w pliku — po zmianie języka tłumaczymy je na bieżący.
    /// Nazwy wpisane przez użytkownika zostają bez zmian.
    mutating func translateDefaultNames(_ localized: (String) -> String = { NSLocalizedString($0, comment: "") }) {
        let english = ["Domyślna": "Default", "Biblioteka": "Library", "Nowa lista": "New list",
                       "Najlepiej oceniane": "Top rated", "Najczęściej grane": "Most played",
                       "Ostatnio dodane": "Recently added", "Nigdy niegrane": "Never played"]
        func translated(_ name: String) -> String {
            if let found = english.first(where: { name == $0.key || name == $0.value }) { return localized(found.key) }
            for prefix in ["Lista ", "List "] where name.hasPrefix(prefix) {
                if let number = Int(name.dropFirst(prefix.count)) { return String(format: localized("Lista %lld"), number) }
            }
            return name
        }
        for i in playlists.indices { playlists[i].name = translated(playlists[i].name) }
        for i in smart.indices { smart[i].name = translated(smart[i].name) }
    }
}
