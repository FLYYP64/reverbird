import Foundation

/// Ocena i statystyki pliku (lub ścieżki CUE), wspólne dla wszystkich playlist.
public struct TrackStats: Codable, Equatable, Sendable {
    public var rating = 0             // 0…5
    public var playCount = 0
    public var lastPlayed: Date?
    public var added: Date?
    public var lossless: LosslessCheck?   // `nil` = nie sprawdzano
    public init() {}
}

public struct Bookmark: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var track: Track
    public var position: Double
    public var created = Date()
}

/// Pozycja na konkretnej playliście.
public struct Pick: Equatable, Hashable, Sendable {
    public let list: UUID, id: UUID
}
