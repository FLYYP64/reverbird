import Foundation

/// Wyszukiwarka stacji w publicznym katalogu radio-browser.info.
public enum RadioDirectory {
    public struct Result: Identifiable, Sendable {
        public let id = UUID()
        public let name: String, url: URL, detail: String
    }

    public static func search(_ query: String) async throws -> [Result] {
        var address = URLComponents(string: "https://de1.api.radio-browser.info/json/stations/search")!
        address.queryItems = [.init(name: "name", value: query), .init(name: "limit", value: "50"),
                              .init(name: "hidebroken", value: "true"), .init(name: "order", value: "clickcount"),
                              .init(name: "reverse", value: "true")]
        var request = URLRequest(url: address.url!, timeoutInterval: 15)
        request.setValue("Reverbird/1.0", forHTTPHeaderField: "User-Agent")
        return parse(try await URLSession.shared.data(for: request).0)
    }

    static func parse(_ data: Data) -> [Result] {
        let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        return list.compactMap { item in
            let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let url = Station.address(item["url_resolved"] as? String ?? "") else { return nil }
            let bitrate = item["bitrate"] as? Int ?? 0
            let detail = [item["countrycode"] as? String, item["codec"] as? String, bitrate > 0 ? "\(bitrate) kb/s" : nil]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return Result(name: name, url: url, detail: detail)
        }
    }
}
