import Foundation

public struct MediaItem: Codable, Equatable, Sendable, Identifiable {
    public var track: Track
    public var modified: Date       // data pliku: niezmienionego nie czytamy drugi raz
    public var added: Date
    var folder = ""                 // wybrany folder, z którego pochodzi
    public var id: String { track.key }
}

/// Spis muzyki z wybranych folderów, trzymany w osobnym pliku.
@MainActor
public final class MediaLibrary: ObservableObject {
    @Published public private(set) var items: [MediaItem]
    @Published public private(set) var scanning: String?
    private let file: URL
    private var generation = 0

    public init(file: URL) {
        self.file = file
        items = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([MediaItem].self, from: $0) } ?? []
    }

    public func scan(_ folders: [URL]) async {
        generation += 1
        let mine = generation
        scanning = "Przeszukuję foldery…"
        let old = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Date()

        let (found, missing) = await Task.detached { () -> ([(Track, Date, String)], [String]) in
            var found: [(Track, Date, String)] = [], missing: [String] = []
            for folder in folders {
                // Folder chwilowo niedostępny (odłączony dysk): zostawiamy to, co o nim wiemy.
                guard FileManager.default.fileExists(atPath: folder.path) else { missing.append(folder.path); continue }
                found += AudioFiles.tracks([folder]).map { track in
                    (track, (try? track.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now,
                     folder.path)
                }
            }
            return (found, missing)
        }.value

        var result: [String: MediaItem] = [:]
        var toRead: [MediaItem] = []
        for (track, modified, folder) in found {
            if var known = old[track.key], known.modified == modified {
                known.folder = folder
                result[track.key] = known
            } else {
                toRead.append(MediaItem(track: track, modified: modified, added: old[track.key]?.added ?? now, folder: folder))
            }
        }
        var done = 0
        await withTaskGroup(of: MediaItem.self) { group in
            var pending = toRead.makeIterator()
            func addNext() {
                guard let item = pending.next() else { return }
                group.addTask {
                    var item = item
                    // Czytanie tagów ściągnęłoby całą chmurę — przeczytamy, gdy plik będzie na dysku.
                    if CloudFolders.isOnlineOnly(item.track.url) { item.modified = .distantPast; return item }
                    item.track = await Metadata.read(item.track.url, artwork: false).fill(item.track)
                    return item
                }
            }
            for _ in 0..<4 { addNext() }
            for await item in group {
                result[item.id] = item
                done += 1
                if done % 20 == 0, mine == generation { scanning = "Czytam tagi: \(done) z \(toRead.count)" }
                if mine == generation { addNext() }
            }
        }
        guard mine == generation else { return }      // w międzyczasie ruszyło nowsze skanowanie
        for item in items where missing.contains(item.folder) && result[item.id] == nil {
            result[item.id] = item
        }
        items = result.values.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        scanning = nil
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: file, options: .atomic)
    }
}
