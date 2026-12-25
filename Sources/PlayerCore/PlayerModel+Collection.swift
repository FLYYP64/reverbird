import Foundation

/// Kolejka, oceny i zakładki.
extension PlayerModel {
    // MARK: Kolejka

    /// Dopisuje zaznaczone do kolejki, a te już w niej — usuwa.
    public func toggleQueued(_ ids: Set<UUID>) {
        for track in playlist.tracks where ids.contains(track.id) {
            let pick = Pick(list: playlist.id, id: track.id)
            if let i = queue.firstIndex(of: pick) { queue.remove(at: i) } else { queue.append(pick) }
        }
    }

    /// Numer w kolejce (od 1) albo `nil`.
    public func queuePosition(_ id: UUID) -> Int? {
        queue.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    public func clearQueue() { queue = [] }

    // MARK: Oceny i statystyki

    public func stats(_ track: Track) -> TrackStats { library.stats[track.key] ?? TrackStats() }
    public func rating(_ track: Track) -> Int { library.stats[track.key]?.rating ?? 0 }

    public func setRating(_ rating: Int, for track: Track) {
        var stats = stats(track)
        stats.rating = min(max(rating, 0), 5)
        library.stats[track.key] = stats
    }

    // MARK: Biblioteka

    public func addFolders(_ folders: [URL]) {
        library.folders += folders.filter { !library.folders.contains($0) }
        rescan()
    }

    public func removeFolder(_ folder: URL) {
        library.folders.removeAll { $0 == folder }
        rescan()
    }

    public func rescan() { Task { await media.scan(library.folders) } }

    public func tracks(of smart: SmartPlaylist) -> [Track] {
        smart.tracks(from: media.items, stats: library.stats)
    }

    /// Wkłada utwory na playlistę o podanym pochodzeniu (tworzy ją raz) i gra od wskazanego.
    public func play(_ tracks: [Track], named name: String, origin: String, from index: Int) {
        guard tracks.indices.contains(index) else { return }
        if let i = library.playlists.firstIndex(where: { $0.origin == origin }) {
            if library.playlists[i].id == playingList { stop() }
            queue.removeAll { $0.list == library.playlists[i].id }
            library.playlists[i].tracks = []
            library.playlists[i].name = name
            select(i)
        } else {
            var list = Playlist(name: name)
            list.origin = origin
            library.playlists.append(list)
            select(library.playlists.count - 1)
        }
        append(tracks)
        readTags(playlist.tracks.filter { $0.duration == 0 })
        play(playlist.tracks[index].id)
    }

    /// Dopisuje utwory z biblioteki na bieżącą playlistę.
    public func addToPlaylist(_ tracks: [Track]) { append(tracks) }

    // MARK: Tagi

    /// Zapisuje tagi w pliku i odświeża wszystkie miejsca, gdzie ten plik widać.
    public func writeTags(_ changes: [TagField: String], to track: Track) async throws {
        guard !track.isStream else { throw DecodeError(errorDescription: String(localized: "Radia nie da się otagować.")) }
        guard track.start == nil else {
            throw DecodeError(errorDescription: String(localized: "Ścieżki CUE opisuje arkusz .cue, nie plik audio."))
        }
        try await TagEditor.write(changes, to: track.url)
        let meta = await Metadata.read(track.url, artwork: false)
        for p in library.playlists.indices {
            for i in library.playlists[p].tracks.indices
            where library.playlists[p].tracks[i].url == track.url && library.playlists[p].tracks[i].start == nil {
                library.playlists[p].tracks[i] = meta.fill(library.playlists[p].tracks[i])
                if library.playlists[p].tracks[i].id == currentID {
                    current = library.playlists[p].tracks[i]
                    onChange()
                }
            }
        }
        if !library.folders.isEmpty { rescan() }
    }

    // MARK: Zakładki

    public func addBookmark() {
        guard let current, !current.isStream else { return }
        library.bookmarks.append(Bookmark(track: current, position: meters.position))
        message = String(localized: "Dodano zakładkę.")
    }

    public func removeBookmark(_ id: UUID) { library.bookmarks.removeAll { $0.id == id } }

    public func play(_ bookmark: Bookmark) {
        for list in [playlist] + library.playlists {
            if let track = list.tracks.first(where: { $0.key == bookmark.track.key }) {
                return start(Pick(list: list.id, id: track.id), at: bookmark.position)
            }
        }
        // Utworu nie ma już na żadnej liście: dokładamy go z powrotem.
        append([bookmark.track])
        if let track = playlist.tracks.last { start(Pick(list: playlist.id, id: track.id), at: bookmark.position) }
    }
}
