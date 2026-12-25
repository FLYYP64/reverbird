import AVFoundation

/// Radio internetowe i podcasty.
extension PlayerModel {
    // MARK: Stacje

    public func addStation(name: String, url: URL) {
        let name = name.trimmingCharacters(in: .whitespaces)
        library.stations.append(Station(name: name.isEmpty ? url.host ?? url.absoluteString : name, url: url))
    }

    public func removeStation(_ id: UUID) { library.stations.removeAll { $0.id == id } }

    /// Stacje trafiają na playlistę „Radio”, więc „następny” i „poprzedni” je przełączają.
    public func playStation(_ station: Station) {
        let tracks = library.stations.map { station -> Track in
            var track = Track(url: station.url)
            (track.title, track.artist) = (station.name, station.name)
            return track
        }
        if let index = library.stations.firstIndex(where: { $0.id == station.id }) {
            play(tracks, named: "Radio", origin: "radio", from: index)
        }
    }

    func startStream(_ track: Track, pick: Pick) {
        engine.stop()
        let station = track.artist.isEmpty ? track.title : track.artist
        adopt(pick, track)
        current?.artist = station
        current?.title = station
        message = String(localized: "Łączę ze stacją \(station)…")
        let stream = RadioStream(url: track.url)
        radio = stream
        var label = "radio"
        stream.onStart = { [weak self, weak stream] info in
            guard let self, self.radio === stream else { return }
            label = [info.codec, info.kbps.map { "\($0) kb/s" }, "radio"].compactMap { $0 }.joined(separator: " · ")
            do {
                try self.engine.startLive(info: label)
                self.message = nil
                if let file = stream?.recordingFile {
                    self.isRecording = true
                    self.message = String(localized: "Nagrywam: \(file.lastPathComponent)")
                }
            } catch { self.message = String(localized: "Nie można odtworzyć: \(error.localizedDescription)") }
            self.sync()
        }
        stream.onAudio = { [weak self, weak stream] buffer, done in
            guard let self, self.radio === stream, self.engine.isLive else { return done() }
            self.engine.enqueue(buffer, done: done)
        }
        stream.onTitle = { [weak self, weak stream] title in
            guard let self, self.radio === stream, !title.isEmpty else { return }
            self.current?.title = title
            self.sync()
        }
        stream.onEnd = { [weak self, weak stream] error in
            guard let self, self.radio === stream else { return }
            self.stopStream()
            self.engine.stop()
            self.message = String(localized: "Stacja \(station) przerwała: \(error ?? String(localized: "koniec nadawania")).")
            self.sync()
        }
        if recordNextStream { stream.recordFromStart = (recordingsFolder, station) }
        recordNextStream = false
        stream.connect()
        sync()
    }

    /// Rozłącza radio; `current` zostaje, więc „odtwarzaj” łączy ponownie.
    func stopStream() {
        radio?.stop()
        radio = nil
        isRecording = false
    }

    public func toggleRecording() {
        guard let radio, let current else { return }
        if isRecording {
            radio.stopRecording()
            isRecording = false
            message = String(localized: "Nagranie zapisane.")
        } else if let file = radio.record(into: recordingsFolder, name: current.artist) {
            isRecording = true
            message = String(localized: "Nagrywam: \(file.lastPathComponent)")
        } else {
            message = String(localized: "Tej stacji nie da się nagrać.")
        }
    }

    // MARK: Chmura (WebDAV)

    /// Pobiera wybrane pliki do folderu „Chmura”; foldery pomija.
    public func fetch(_ entries: [WebDAV.Entry], from server: CloudServer, password: String) async throws -> [URL] {
        // Nazwy przychodzą z serwera: żadnych ukośników ani „..”.
        func clean(_ s: String) -> String {
            let name = String(s.map { "/:\\".contains($0) ? "-" : $0 }.drop { $0 == "." || $0 == "-" }.suffix(150))
            return name.isEmpty ? "plik" : name
        }
        let folder = cloudFolder.appendingPathComponent(clean(server.name))
        var files: [URL] = []
        for entry in entries where !entry.isFolder {
            let parent = entry.url.deletingLastPathComponent().lastPathComponent
            let target = folder.appendingPathComponent(clean(parent)).appendingPathComponent(clean(entry.name))
            let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? nil
            if size != entry.size || entry.size == 0 {          // już pobrany — nie ciągniemy drugi raz
                try await WebDAV.download(entry.url, user: server.user, password: password, to: target)
            }
            files.append(target)
        }
        return files
    }

    public func password(of server: CloudServer) -> String { scrobbler.secrets["webdav.\(server.id.uuidString)"] ?? "" }

    public func addServer(_ server: CloudServer, password: String) {
        library.servers.append(server)
        scrobbler.secrets["webdav.\(server.id.uuidString)"] = password
    }

    public func removeServer(_ id: UUID) {
        library.servers.removeAll { $0.id == id }
        scrobbler.secrets["webdav.\(id.uuidString)"] = nil
    }

    // MARK: Podcasty

    private func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status < 400 else { throw DecodeError(errorDescription: String(localized: "Serwer odpowiedział \(status).")) }
        return data
    }

    public func subscribe(_ url: URL) async throws {
        guard let feed = Feed.parse(try await fetch(url)) else {
            throw DecodeError(errorDescription: String(localized: "Pod tym adresem nie ma kanału podcastu."))
        }
        if let i = library.podcasts.firstIndex(where: { $0.url == url }) { return merge(feed, into: i) }
        library.podcasts.append(Podcast(url: url, title: feed.title.isEmpty ? url.host ?? "Podcast" : feed.title,
                                        episodes: Array(feed.episodes.prefix(100))))
    }

    /// Nowe odcinki z kanału; pobrane zostają, nawet gdy kanał już ich nie wymienia.
    private func merge(_ feed: Feed, into index: Int) {
        let old = library.podcasts[index].episodes
        let known = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var episodes = feed.episodes.prefix(100).map { episode in
            var episode = episode
            episode.file = known[episode.id]?.file
            return episode
        }
        let listed = Set(episodes.map(\.id))
        episodes += old.filter { $0.file != nil && !listed.contains($0.id) }
        library.podcasts[index].episodes = episodes
    }

    public func refreshPodcasts() async {
        var failed: [String] = []
        for podcast in library.podcasts {
            do {
                guard let feed = Feed.parse(try await fetch(podcast.url)) else { throw DecodeError(errorDescription: String(localized: "")) }
                if let i = library.podcasts.firstIndex(where: { $0.id == podcast.id }) { merge(feed, into: i) }
            } catch { failed.append(podcast.title) }
        }
        if !failed.isEmpty { message = String(localized: "Nie udało się odświeżyć: \(failed.joined(separator: ", "))") }
    }

    public func unsubscribe(_ id: UUID) { library.podcasts.removeAll { $0.id == id } }

    public func download(_ episodeID: String, of podcastID: UUID) async throws {
        guard let podcast = library.podcasts.first(where: { $0.id == podcastID }),
              let episode = podcast.episodes.first(where: { $0.id == episodeID }) else { return }
        let (temp, response) = try await URLSession.shared.download(from: episode.url)
        defer { try? FileManager.default.removeItem(at: temp) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status < 400 else { throw DecodeError(errorDescription: String(localized: "Serwer odpowiedział \(status).")) }

        // Nazwy z kanału są cudze: żadnych ukośników ani kropek na początku.
        func clean(_ s: String) -> String {
            let name = String(s.map { "/:\\".contains($0) ? "-" : $0 }.drop { $0 == "." || $0 == "-" }.prefix(100))
            return name.isEmpty ? "odcinek" : name
        }
        let folder = podcastsFolder.appendingPathComponent(clean(podcast.title))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let listed = episode.url.pathExtension.lowercased()
        let ext = Decoder.extensions.contains(listed) ? listed : "mp3"
        var target = folder.appendingPathComponent("\(clean(episode.title)).\(ext)")
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("\(clean(episode.title)) (\(number)).\(ext)")
            number += 1
        }
        try FileManager.default.moveItem(at: temp, to: target)
        guard let p = library.podcasts.firstIndex(where: { $0.id == podcastID }),
              let e = library.podcasts[p].episodes.firstIndex(where: { $0.id == episodeID }) else { return }
        library.podcasts[p].episodes[e].file = target
    }

    public func playEpisode(_ episodeID: String, of podcastID: UUID) {
        guard let podcast = library.podcasts.first(where: { $0.id == podcastID }) else { return }
        let downloaded = podcast.episodes.filter { $0.file != nil }
        guard let index = downloaded.firstIndex(where: { $0.id == episodeID }) else { return }
        let tracks = downloaded.map { episode -> Track in
            var track = Track(url: episode.file!)
            (track.title, track.artist, track.duration) = (episode.title, podcast.title, episode.duration)
            return track
        }
        play(tracks, named: podcast.title, origin: "podcast:\(podcast.id.uuidString)", from: index)
    }
}
