import CryptoKit
import Foundation
import Security

public protocol SecretStore: AnyObject {
    subscript(key: String) -> String? { get set }
}

/// Tokeny serwisów trzymamy w pęku kluczy, nie w pliku stanu.
public final class Keychain: SecretStore {
    public init() {}

    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.reverbird",
         kSecAttrAccount as String: key]
    }

    public subscript(key: String) -> String? {
        get {
            var found: CFTypeRef?
            let q = query(key).merging([kSecReturnData as String: true]) { a, _ in a }
            guard SecItemCopyMatching(q as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            SecItemDelete(query(key) as CFDictionary)
            guard let newValue, !newValue.isEmpty else { return }
            SecItemAdd(query(key).merging([kSecValueData as String: Data(newValue.utf8)]) { a, _ in a } as CFDictionary, nil)
        }
    }
}

public enum ScrobbleService: String, Codable, CaseIterable, Sendable {
    case listenbrainz, lastfm, librefm

    public var name: String {
        switch self {
        case .listenbrainz: "ListenBrainz"
        case .lastfm: "Last.fm"
        case .librefm: "Libre.fm"
        }
    }
    var endpoint: URL {
        switch self {
        case .listenbrainz: URL(string: "https://api.listenbrainz.org/1/submit-listens")!
        case .lastfm: URL(string: "https://ws.audioscrobbler.com/2.0/")!
        case .librefm: URL(string: "https://libre.fm/2.0/")!
        }
    }
    var authPage: String { self == .lastfm ? "https://www.last.fm/api/auth/" : "https://libre.fm/api/auth/" }
}

public struct Listen: Codable, Equatable, Sendable {
    public var artist: String, title: String, album: String
    public var duration: Double
    public var timestamp: Int
    public var service: ScrobbleService?

    public init(artist: String, title: String, album: String, duration: Double, timestamp: Int) {
        (self.artist, self.title, self.album, self.duration, self.timestamp) = (artist, title, album, duration, timestamp)
    }

    /// Zasady Last.fm: utwór dłuższy niż 30 s, z wykonawcą.
    public init?(track: Track, started: Date) {
        guard !track.isStream, track.duration > 30, !track.artist.isEmpty, !track.title.isEmpty else { return nil }
        self.init(artist: track.artist, title: track.title, album: track.album, duration: track.duration,
                  timestamp: Int(started.timeIntervalSince1970))
    }
}

public struct Scrobbler {
    public enum Outcome: Sendable { case sent, retry, rejected }

    public let secrets: SecretStore
    var endpoints: [ScrobbleService: URL]

    public init(secrets: SecretStore = Keychain(), endpoints: [ScrobbleService: URL] = [:]) {
        (self.secrets, self.endpoints) = (secrets, endpoints)
    }

    public var active: [ScrobbleService] {
        ScrobbleService.allCases.filter { secrets[$0 == .listenbrainz ? "listenbrainz.token" : "\($0.rawValue).session"] != nil }
    }

    static func signature(_ parameters: [String: String], secret: String) -> String {
        let text = parameters.filter { $0.key != "format" }.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined() + secret
        return Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func post(_ service: ScrobbleService, _ parameters: [String: String], secret: String) -> URLRequest {
        var all = parameters
        all["api_sig"] = Self.signature(parameters, secret: secret)
        all["format"] = "json"
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var request = URLRequest(url: endpoints[service] ?? service.endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(all.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }
            .joined(separator: "&").utf8)
        return request
    }

    func request(for listen: Listen, service: ScrobbleService) -> URLRequest? {
        if service == .listenbrainz {
            guard let token = secrets["listenbrainz.token"] else { return nil }
            var meta: [String: Any] = ["artist_name": listen.artist, "track_name": listen.title,
                                       "additional_info": ["duration": Int(listen.duration), "media_player": "Reverbird"]]
            if !listen.album.isEmpty { meta["release_name"] = listen.album }
            var request = URLRequest(url: endpoints[service] ?? service.endpoint, timeoutInterval: 15)
            request.httpMethod = "POST"
            request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: [
                "listen_type": "single", "payload": [["listened_at": listen.timestamp, "track_metadata": meta]]])
            return request
        }
        let name = service.rawValue
        guard let key = secrets["\(name).key"], let secret = secrets["\(name).secret"],
              let session = secrets["\(name).session"] else { return nil }
        var parameters = ["method": "track.scrobble", "api_key": key, "sk": session, "artist": listen.artist,
                          "track": listen.title, "timestamp": String(listen.timestamp), "duration": String(Int(listen.duration))]
        if !listen.album.isEmpty { parameters["album"] = listen.album }
        return post(service, parameters, secret: secret)
    }

    public func send(_ listen: Listen, to service: ScrobbleService) async -> Outcome {
        guard let request = request(for: listen, service: service) else { return .rejected }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .retry }
        if service == .listenbrainz { return status < 300 ? .sent : status == 400 ? .rejected : .retry }
        let error = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? Int
        if let error {
            // 9: wygasła sesja, 11/16/29: serwis chwilowo nie przyjmuje.
            return [9, 11, 16, 29].contains(error) ? .retry : .rejected
        }
        return status < 300 ? .sent : .retry
    }

    /// Last.fm i Libre.fm, krok 1: token i adres strony, na której użytkownik zatwierdza dostęp.
    public func authorization(_ service: ScrobbleService) async throws -> (token: String, page: URL) {
        let json = try await call(service, ["method": "auth.getToken"])
        guard let token = json["token"] as? String, let key = secrets["\(service.rawValue).key"],
              var page = URLComponents(string: service.authPage) else { throw failure(json) }
        page.queryItems = [.init(name: "api_key", value: key), .init(name: "token", value: token)]
        return (token, page.url!)
    }

    /// Krok 2: po zatwierdzeniu w przeglądarce.
    public func finishAuthorization(_ service: ScrobbleService, token: String) async throws {
        let json = try await call(service, ["method": "auth.getSession", "token": token])
        guard let key = (json["session"] as? [String: Any])?["key"] as? String else { throw failure(json) }
        secrets["\(service.rawValue).session"] = key
    }

    private func call(_ service: ScrobbleService, _ parameters: [String: String]) async throws -> [String: Any] {
        guard let key = secrets["\(service.rawValue).key"], let secret = secrets["\(service.rawValue).secret"] else {
            throw DecodeError(errorDescription: String(localized: "Wpisz klucz API i sekret."))
        }
        var all = parameters
        all["api_key"] = key
        let (data, _) = try await URLSession.shared.data(for: post(service, all, secret: secret))
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func failure(_ json: [String: Any]) -> DecodeError {
        DecodeError(errorDescription: json["message"] as? String ?? String(localized: "Serwis nie odpowiedział jak trzeba."))
    }
}
