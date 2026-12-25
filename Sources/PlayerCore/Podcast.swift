import Foundation

public struct Episode: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var url: URL
    public var date: Date?
    public var duration: Double = 0
    public var file: URL?             // pobrany
}

public struct Podcast: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var url: URL
    public var title: String
    public var episodes: [Episode]
}

/// Kanał RSS albo Atom.
public final class Feed: NSObject, XMLParserDelegate {
    public private(set) var title = ""
    public private(set) var episodes: [Episode] = []

    private var text = ""
    private var item: (title: String, guid: String, url: URL?, date: Date?, duration: Double)?
    private var isFeed = false

    public static func parse(_ data: Data) -> Feed? {
        let feed = Feed(), parser = XMLParser(data: data)
        parser.delegate = feed
        parser.parse()                 // ucięty kanał i tak daje to, co zdążył
        return feed.isFeed && !(feed.title.isEmpty && feed.episodes.isEmpty) ? feed : nil
    }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                       qualifiedName: String?, attributes: [String: String]) {
        text = ""
        switch name {
        case "rss", "feed", "rdf:RDF": isFeed = true
        case "item", "entry": item = ("", "", nil, nil, 0)
        case "enclosure": setURL(attributes["url"])
        case "link" where attributes["rel"] == "enclosure": setURL(attributes["href"])
        default: break
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    public func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        guard item != nil else {
            if name == "title", title.isEmpty { title = value }
            return
        }
        switch name {
        case "title": item!.title = value
        case "guid", "id": item!.guid = value
        case "pubDate", "published", "updated": item!.date = item!.date ?? Self.date(value)
        case "itunes:duration": item!.duration = value.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
        case "item", "entry":
            if let found = item, let url = found.url {
                let id = found.guid.isEmpty ? url.absoluteString : found.guid
                if !episodes.contains(where: { $0.id == id }) {
                    episodes.append(Episode(id: id, title: found.title.isEmpty ? url.lastPathComponent : found.title,
                                            url: url, date: found.date, duration: found.duration))
                }
            }
            item = nil
        default: break
        }
    }

    /// Tylko sieć: kanał nie może wskazać pliku na dysku.
    private func setURL(_ string: String?) {
        guard item != nil, let string, let url = URL(string: string),
              ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        item!.url = url
    }

    private static func date(_ string: String) -> Date? {
        if let date = ISO8601DateFormatter().date(from: string) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }
}
