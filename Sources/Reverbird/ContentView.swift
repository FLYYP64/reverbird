import AppKit
import PlayerCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: PlayerModel
    @StateObject private var tools = TrackTools()

    private var skin: Skin { Skin.current(model.library.settings) }

    var body: some View {
        VStack(spacing: 0) {
            PlayerPanel(model: model)
            Divider()
            tabs
            toolbar
            trackList
            footer
        }
        .skinned(skin)
        .trackTools($tools, job: tools.job, model: model)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.library.playlists.enumerated()), id: \.element.id) { index, list in
                    Button(list.name) { model.select(index) }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(index == model.library.selected ? skin.accent.opacity(0.25) : .clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                        .contextMenu {
                            Button("Zmień nazwę…") { rename(index) }
                            Button("Usuń playlistę") { model.delete(index) }
                                .disabled(model.library.playlists.count == 1)
                        }
                }
                Button { model.newPlaylist() } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain).padding(.horizontal, 6).help("Nowa playlista")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
    }

    private var toolbar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Szukaj", text: $model.search).textFieldStyle(.plain)
            Menu("Sortuj") {
                Button("Wg tytułu") { model.sort(by: .title) }
                Button("Wg wykonawcy") { model.sort(by: .artist) }
                Button("Wg czasu") { model.sort(by: .duration) }
                Button("Wg ścieżki pliku") { model.sort(by: .path) }
            }.fixedSize()
        }
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    private var trackList: some View {
        let tracks = model.playlist.matching(model.search)
        let numbers = Dictionary(uniqueKeysWithValues: model.playlist.tracks.enumerated().map { ($1.id, $0 + 1) })
        return List(selection: $model.selection) {
            ForEach(tracks) { track in
                HStack {
                    if model.library.settings.showNumbers {
                        Text("\(numbers[track.id] ?? 0).").foregroundStyle(.secondary).monospacedDigit()
                    }
                    if model.library.settings.twoLineRows {
                        VStack(alignment: .leading) {
                            Text(track.title).lineLimit(1)
                            Text(track.isStream ? track.url.host ?? "" : track.artist.isEmpty ? track.url.pathExtension.uppercased() : track.artist)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } else {
                        Text(track.isStream ? track.title : track.display).lineLimit(1)
                    }
                    Spacer()
                    if let position = model.queuePosition(track.id) {
                        Text("[\(position)]").foregroundStyle(skin.accent).monospacedDigit().help("Miejsce w kolejce")
                    }
                    if let check = model.losslessCheck(track), [.suspect, .uncertain].contains(check.verdict) { LosslessMark(check: check) }
                    if model.rating(track) > 0 {
                        Text(String(repeating: "★", count: model.rating(track))).font(.caption2).foregroundStyle(skin.accent)
                    }
                    Text(track.duration > 0 ? clock(track.duration) : "").monospacedDigit().foregroundStyle(.secondary)
                }
                .foregroundStyle(track.id == model.currentID ? skin.accent : Color.primary)
                .listRowBackground(model.selection.contains(track.id) ? skin.accent.opacity(0.22) : Color.clear)
            }
            // Przestawianie tylko bez filtra — inaczej pozycje by się nie zgadzały.
            .onMove(perform: model.search.isEmpty ? { model.move(from: $0, to: $1) } : nil)
        }
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: UUID.self) { ids in
            if !ids.isEmpty {
                Button("Odtwórz") { if let id = first(of: ids) { model.play(id) } }
                Button("Pokaż w Finderze") {
                    NSWorkspace.shared.activateFileViewerSelecting(
                        model.playlist.tracks.filter { ids.contains($0.id) && !$0.isStream }.map(\.url))
                }
                Divider()
                Button("Do kolejki / z kolejki") { model.toggleQueued(ids) }
                if !model.queue.isEmpty { Button("Wyczyść kolejkę") { model.clearQueue() } }
                Menu("Ocena") {
                    ForEach((0...5).reversed(), id: \.self) { stars in
                        Button(stars == 0 ? String(localized: "Bez oceny") : String(repeating: "★", count: stars)) {
                            for track in model.playlist.tracks where ids.contains(track.id) { model.setRating(stars, for: track) }
                        }
                    }
                }
                Divider()
                Button("Edytuj tagi…") { tools.editTags(model.playlist.tracks.filter { ids.contains($0.id) }) }
                Button("Konwertuj…") { tools.convert(model.playlist.tracks.filter { ids.contains($0.id) }) }
                LosslessButton(model: model) { model.playlist.tracks.filter { ids.contains($0.id) } }
                Divider()
                Button("Usuń z listy") { model.remove(ids) }
            }
        } primaryAction: { ids in
            if let id = first(of: ids) { model.play(id) }
        }
        .onDeleteCommand { model.remove(model.selection) }
    }

    private var footer: some View {
        HStack {
            Text(model.message ?? "").foregroundStyle(skin.accent).lineLimit(1)
            Spacer()
            let total = model.playlist.tracks.reduce(0) { $0 + $1.duration }
            Text("\(model.playlist.tracks.count) utw. · \(clock(total))").foregroundStyle(.secondary)
        }
        .font(.caption).padding(.horizontal, 12).padding(.vertical, 5)
    }

    private func first(of ids: Set<UUID>) -> UUID? {
        model.playlist.tracks.first { ids.contains($0.id) }?.id
    }

    private func rename(_ index: Int) {
        if let name = prompt(String(localized: "Nazwa playlisty"), value: model.library.playlists[index].name) { model.rename(index, to: name) }
    }
}
