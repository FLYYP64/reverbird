import Foundation

public struct Track: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var url: URL
    public var title: String
    public var artist = ""
    public var duration: Double = 0
    public var album = ""
    public var genre = ""
    public var year = ""
    public var start: Double?         // ścieżka z CUE: fragment pliku
    public var end: Double?

    public init(url: URL) {
        self.url = url
        title = url.deletingPathExtension().lastPathComponent
    }

    /// Starsze pliki stanu nie mają części pól.
    public init(from decoder: any Swift.Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        url = try c.decode(URL.self, forKey: .url)
        title = try c.decode(String.self, forKey: .title)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        read(.artist, &artist); read(.duration, &duration); read(.album, &album); read(.genre, &genre); read(.year, &year)
        start = try? c.decode(Double.self, forKey: .start)
        end = try? c.decode(Double.self, forKey: .end)
    }

    /// Ten sam plik (i ta sama ścieżka CUE) ma ten sam klucz.
    public var key: String {
        let file = url.isFileURL ? url.path : url.absoluteString
        return start.map { "\(file)#\($0)" } ?? file
    }
    public var segment: Segment? { start.map { Segment(start: $0, end: end) } }

    public var display: String { artist.isEmpty ? title : "\(artist) – \(title)" }
}

public enum SortKey: Sendable { case title, artist, duration, path }

public struct Playlist: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var tracks: [Track] = []
    public var origin: String?        // z czego powstała (biblioteka, lista inteligentna)

    public init(name: String) { self.name = name }

    public mutating func add(_ new: [Track]) {
        // Każda pozycja dostaje własne id, więc ten sam plik może wystąpić dwa razy.
        tracks += new.map { var t = $0; t.id = UUID(); return t }
    }

    public func matching(_ query: String) -> [Track] {
        let q = searchFold(query)
        return q.isEmpty ? tracks : tracks.filter { searchFold($0.display).contains(q) }
    }

    public mutating func sort(by key: SortKey) {
        func less(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        tracks.sort {
            switch key {
            case .title: less($0.title, $1.title)
            case .artist: less($0.display, $1.display)
            case .duration: $0.duration < $1.duration
            case .path: less($0.url.path, $1.url.path)
            }
        }
    }

    /// Pierwszy utwór po `current`, który przetrwa usunięcie `ids`.
    public func survivor(after current: UUID, removing ids: Set<UUID>) -> UUID? {
        guard let i = tracks.firstIndex(where: { $0.id == current }) else { return nil }
        return tracks[(i + 1)...].first { !ids.contains($0.id) }?.id
    }

}

/// Do porównywania bez wielkości liter i polskich znaków.
func searchFold(_ s: String) -> String {
    // ł nie rozkłada się na l + znak diakrytyczny, więc zamieniamy ręcznie.
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .replacingOccurrences(of: "ł", with: "l")
}
