import Foundation

public enum RuleField: String, Codable, CaseIterable, Sendable {
    case title, artist, album, genre, year, path, duration, rating, playCount, addedDays, playedDays

    public var isNumber: Bool {
        switch self {
        case .title, .artist, .album, .genre, .path: false
        default: true
        }
    }
}

public enum RuleOp: String, Codable, CaseIterable, Sendable { case contains, notContains, equals, atLeast, atMost }

public enum SmartSort: String, Codable, CaseIterable, Sendable { case artist, title, added, rating, playCount, random }

public struct Rule: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var field: RuleField
    public var op: RuleOp
    public var value: String

    public init(_ field: RuleField, _ op: RuleOp, _ value: String) { (self.field, self.op, self.value) = (field, op, value) }
}

/// Lista układana sama z biblioteki według reguł.
public struct SmartPlaylist: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var rules: [Rule]
    public var matchAll: Bool
    public var sort: SmartSort
    public var limit: Int            // 0 = bez limitu

    public init(name: String, rules: [Rule] = [], matchAll: Bool = true, sort: SmartSort = .artist, limit: Int = 0) {
        (self.name, self.rules, self.matchAll, self.sort, self.limit) = (name, rules, matchAll, sort, limit)
    }

    public static var builtIn: [SmartPlaylist] { [
        SmartPlaylist(name: String(localized: "Najlepiej oceniane"), rules: [Rule(.rating, .atLeast, "4")], sort: .rating),
        SmartPlaylist(name: String(localized: "Najczęściej grane"), rules: [Rule(.playCount, .atLeast, "1")], sort: .playCount, limit: 50),
        SmartPlaylist(name: String(localized: "Ostatnio dodane"), rules: [Rule(.addedDays, .atMost, "30")], sort: .added),
        SmartPlaylist(name: String(localized: "Nigdy niegrane"), rules: [Rule(.playCount, .atMost, "0")]),
    ] }

    public func tracks(from items: [MediaItem], stats: [String: TrackStats], now: Date = Date()) -> [Track] {
        // Reguła bez sensownej wartości (np. w trakcie wpisywania) nie filtruje.
        let active = rules.filter { $0.field.isNumber ? Double($0.value) != nil : !$0.value.isEmpty }
        var found = items.filter { item in
            guard !active.isEmpty else { return true }
            let results = active.lazy.map { matches($0, item, stats[item.id] ?? TrackStats(), now) }
            return matchAll ? results.allSatisfy { $0 } : results.contains(true)
        }
        func text(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        func count(_ item: MediaItem) -> Int { stats[item.id]?.playCount ?? 0 }
        func rating(_ item: MediaItem) -> Int { stats[item.id]?.rating ?? 0 }
        switch sort {
        case .artist: found.sort { text($0.track.display, $1.track.display) }
        case .title: found.sort { text($0.track.title, $1.track.title) }
        case .added: found.sort { $0.added > $1.added }
        case .rating: found.sort { rating($0) > rating($1) }
        case .playCount: found.sort { count($0) > count($1) }
        // Kolejność losowa, ale stała do zamknięcia programu — inaczej lista skakałaby przy każdym odświeżeniu.
        case .random: found.sort { $0.track.id.hashValue < $1.track.id.hashValue }
        }
        return (limit > 0 ? Array(found.prefix(limit)) : found).map(\.track)
    }

    private func matches(_ rule: Rule, _ item: MediaItem, _ stats: TrackStats, _ now: Date) -> Bool {
        let track = item.track
        func days(_ date: Date?) -> Double { date.map { now.timeIntervalSince($0) / 86400 } ?? .infinity }
        if rule.field.isNumber {
            guard let wanted = Double(rule.value) else { return true }
            let value: Double = switch rule.field {
            case .year: Double(track.year.prefix(4)) ?? 0
            case .duration: track.duration
            case .rating: Double(stats.rating)
            case .playCount: Double(stats.playCount)
            case .addedDays: days(item.added)
            case .playedDays: days(stats.lastPlayed)
            default: 0
            }
            return switch rule.op {
            case .atLeast: value >= wanted
            case .atMost: value <= wanted
            case .notContains: value != wanted
            default: value == wanted
            }
        }
        let value: String = switch rule.field {
        case .title: track.title
        case .artist: track.artist
        case .album: track.album
        case .genre: track.genre
        default: track.url.path
        }
        let (a, b) = (searchFold(value), searchFold(rule.value))
        return switch rule.op {
        case .contains: a.contains(b)
        case .notContains: !a.contains(b)
        case .equals: a == b
        case .atLeast: a >= b
        case .atMost: a <= b
        }
    }
}
