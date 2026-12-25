import Foundation

public struct CloudServer: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var url: URL
    public var user: String
    public init(name: String, url: URL, user: String) { (self.name, self.url, self.user) = (name, url, user) }
}

/// Minimalny klient WebDAV (Nextcloud, ownCloud, NAS): przeglądanie i pobieranie.
public enum WebDAV {
    public struct Entry: Identifiable, Sendable, Equatable {
        public let url: URL
        public let name: String
        public let isFolder: Bool
        public let size: Int
        public var id: URL { url }
    }

    private static func request(_ url: URL, user: String, password: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if !user.isEmpty {
            request.setValue("Basic " + Data("\(user):\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status == 401 || status == 403 { throw DecodeError(errorDescription: String(localized: "Zła nazwa użytkownika lub hasło.")) }
        guard status < 300 else { throw DecodeError(errorDescription: String(localized: "Serwer odpowiedział \(status).")) }
    }

    /// Przekierowanie na inny serwer mogłoby wynieść hasło, więc go nie wykonujemy.
    private final class SameHost: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            request.url?.host == task.originalRequest?.url?.host ? request : nil
        }
    }

    public static func list(_ url: URL, user: String, password: String) async throws -> [Entry] {
        var request = request(url, user: user, password: password)
        request.httpMethod = "PROPFIND"
        request.setValue("1", forHTTPHeaderField: "Depth")
        let (data, response) = try await URLSession.shared.data(for: request, delegate: SameHost())
        try check(response)
        return parse(data, base: url)
    }

    static func download(_ url: URL, user: String, password: String, to target: URL) async throws {
        let (temp, response) = try await URLSession.shared.download(for: request(url, user: user, password: password),
                                                                    delegate: SameHost())
        defer { try? FileManager.default.removeItem(at: temp) }
        try check(response)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: temp, to: target)
    }

    static func parse(_ data: Data, base: URL) -> [Entry] {
        let reader = Reader(), parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        parser.parse()
        func trimmed(_ path: String) -> String { path.hasSuffix("/") ? String(path.dropLast()) : path }
        return reader.found.compactMap { item -> Entry? in
            guard let url = URL(string: item.href, relativeTo: base)?.absoluteURL,
                  url.host == base.host, url.port == base.port, trimmed(url.path) != trimmed(base.path) else { return nil }
            let encoded = trimmed(url.absoluteString).split(separator: "/").last.map(String.init) ?? ""
            let name = encoded.removingPercentEncoding ?? encoded
            guard !name.isEmpty, item.folder || AudioFiles.extensions.contains((name as NSString).pathExtension.lowercased())
            else { return nil }
            return Entry(url: url, name: name, isFolder: item.folder, size: item.size)
        }
        .sorted { $0.isFolder != $1.isFolder ? $0.isFolder : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var found: [(href: String, folder: Bool, size: Int)] = []
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            text = ""
            if name == "response" { found.append(("", false, 0)) }
            if name == "collection", !found.isEmpty { found[found.count - 1].folder = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard !found.isEmpty else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if name == "href" { found[found.count - 1].href = value }
            if name == "getcontentlength" { found[found.count - 1].size = Int(value) ?? 0 }
        }
    }
}

/// Foldery programów synchronizujących (Google Drive, Dropbox, OneDrive, iCloud).
public enum CloudFolders {
    public static func detected(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let storage = home.appendingPathComponent("Library/CloudStorage")
        let listed = (try? FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil,
                                                                   options: .skipsHiddenFiles)) ?? []
        let other = ["Library/Mobile Documents/com~apple~CloudDocs", "Dropbox", "Google Drive", "OneDrive"]
            .map { home.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        return listed + other
    }

    /// Plik widoczny na dysku, ale z treścią tylko w chmurze.
    static func isOnlineOnly(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// Czytanie wymusza pobranie; robimy to poza głównym wątkiem.
    static func download(_ url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {}
    }
}
