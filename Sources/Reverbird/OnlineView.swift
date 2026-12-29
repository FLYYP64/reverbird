import PlayerCore
import SwiftUI

private final class OnlineState: ObservableObject {
    @Published var tab = 0
    @Published var address = ""
    @Published var name = ""
    @Published var query = ""
    @Published var results: [RadioDirectory.Result] = []
    @Published var feed = ""
    @Published var podcast: UUID?
    @Published var busy: Set<String> = []
    @Published var status = ""
    @Published var video = ""
}

struct OnlineView: View {
    @ObservedObject var model: PlayerModel
    @StateObject private var state = OnlineState()

    private var skin: Skin { Skin.current(model.library.settings) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $state.tab) {
                Text("Radio").tag(0)
                Text("Podcasty").tag(1)
                Text("YouTube").tag(2)
                Text("Chmura").tag(3)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 400).padding(10)
            switch state.tab {
            case 0: radio
            case 1: podcasts
            case 2: youTube
            default: CloudView(model: model)
            }
            HStack {
                Text(state.status.isEmpty ? model.message ?? "" : state.status).lineLimit(2)
                Spacer()
            }
            .font(.caption).foregroundStyle(.secondary).padding(8)
        }
        .frame(minWidth: 620, minHeight: 440)
        .skinned(skin)
    }

    // MARK: Radio

    private var radio: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Szukaj stacji w katalogu radio-browser.info", text: $state.query).onSubmit(search)
                Button("Szukaj", action: search).disabled(state.query.isEmpty)
                if !state.results.isEmpty { Button("Wyczyść") { state.results = [] } }
            }
            if state.results.isEmpty {
                List {
                    ForEach(model.library.stations) { station in
                        HStack {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .foregroundStyle(model.current?.url == station.url ? skin.accent : .secondary)
                            Text(station.name).lineLimit(1)
                            Spacer()
                            Button("Słuchaj") { model.playStation(station) }
                            Button { model.removeStation(station.id) } label: { Image(systemName: "trash") }.help("Usuń stację")
                        }
                    }
                }
            } else {
                List(state.results) { result in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(result.name).lineLimit(1)
                            Text(result.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Dodaj i słuchaj") { add(result.name, result.url); state.results = [] }
                        Button("Dodaj") { add(result.name, result.url, play: false) }
                    }
                }
            }
            HStack {
                TextField("Nazwa", text: $state.name).frame(width: 150)
                TextField("Adres stacji (http://…, .pls, .m3u)", text: $state.address)
                Button("Dodaj stację") {
                    guard let url = Station.address(state.address) else {
                        state.status = String(localized: "To nie jest adres stacji.")
                        return
                    }
                    add(state.name, url, play: false)
                    (state.name, state.address, state.status) = ("", "", "")
                }
                .disabled(state.address.isEmpty)
            }
            HStack {
                Button { model.toggleRecording() } label: {
                    Label(model.isRecording ? "Zakończ nagrywanie" : "Nagrywaj",
                          systemImage: model.isRecording ? "stop.circle.fill" : "record.circle")
                }
                .disabled(model.current?.isStream != true || !model.isPlaying)
                Button("Pokaż nagrania") { open(model.recordingsFolder) }
                Spacer()
            }
        }
        .padding(.horizontal, 10)
    }

    private func search() {
        let query = state.query
        state.status = String(localized: "Szukam…")
        Task { @MainActor in
            do {
                state.results = try await RadioDirectory.search(query)
                state.status = state.results.isEmpty ? String(localized: "Nic nie znaleziono.") : ""
            } catch { state.status = error.localizedDescription }
        }
    }

    private func add(_ name: String, _ url: URL, play: Bool = true) {
        model.addStation(name: name, url: url)
        if play, let station = model.library.stations.last { model.playStation(station) }
    }

    // MARK: Podcasty

    private var podcasts: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Adres kanału RSS", text: $state.feed).onSubmit(subscribe)
                Button("Subskrybuj", action: subscribe).disabled(state.feed.isEmpty)
                Button("Odśwież") {
                    state.status = String(localized: "Odświeżam…")
                    Task { @MainActor in await model.refreshPodcasts(); state.status = "" }
                }
                .disabled(model.library.podcasts.isEmpty)
            }
            HSplitView {
                List(selection: $state.podcast) {
                    ForEach(model.library.podcasts) { podcast in
                        Text(podcast.title).lineLimit(2).tag(Optional(podcast.id))
                            .contextMenu { Button("Anuluj subskrypcję") { model.unsubscribe(podcast.id) } }
                    }
                }
                .frame(minWidth: 150, idealWidth: 180, maxWidth: 280)
                episodes.frame(maxWidth: .infinity)
            }
            HStack {
                Button("Pokaż pobrane") { open(model.podcastsFolder) }
                Spacer()
            }
        }
        .padding(.horizontal, 10)
    }

    private var episodes: some View {
        let podcast = model.library.podcasts.first { $0.id == state.podcast } ?? model.library.podcasts.first
        return List {
            if podcast == nil {
                Text("Wklej adres kanału RSS, żeby zasubskrybować podcast.").foregroundStyle(.secondary)
            }
            ForEach(podcast?.episodes ?? []) { episode in
                HStack {
                    VStack(alignment: .leading) {
                        Text(episode.title).lineLimit(2)
                        Text([episode.date?.formatted(date: .abbreviated, time: .omitted),
                              episode.duration > 0 ? clock(episode.duration) : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if episode.file != nil {
                        Button("Odtwórz") { model.playEpisode(episode.id, of: podcast!.id) }
                    } else if state.busy.contains(episode.id) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Pobierz") { download(episode.id, of: podcast!.id) }
                    }
                }
            }
        }
    }

    // MARK: YouTube

    private var youTube: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Adres filmu na YouTube", text: $state.video).onSubmit(downloadVideo)
                Button("Pobierz", action: downloadVideo).disabled(state.video.isEmpty || model.youTubeProgress != nil)
            }
            if let progress = model.youTubeProgress {
                HStack {
                    // Po pobraniu FFmpeg przerabia plik, a tego postępu yt-dlp nie podaje.
                    if progress > 0 && progress < 1 { ProgressView(value: progress) } else { ProgressView().progressViewStyle(.linear) }
                    Button("Przerwij") { model.cancelYouTube() }
                }
            }
            Picker("Format", selection: $model.library.settings.youTubeFormat) {
                Text(verbatim: "MP3").tag(YouTube.Format.mp3)
                Text("Oryginał (bez konwersji)").tag(YouTube.Format.original)
                Text(verbatim: "FLAC").tag(YouTube.Format.flac)
                Text(verbatim: "WAV").tag(YouTube.Format.wav)
            }
            .fixedSize()
            Text("YouTube ma tylko dźwięk stratny. Oryginał, FLAC i WAV brzmią tak samo, a oryginał zajmuje najmniej miejsca. Okładkę zapisuje tylko MP3.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Logowanie z przeglądarki", selection: $model.library.settings.youTubeBrowser) {
                Text("Bez logowania").tag("")
                ForEach(browsers, id: \.self) { Text(verbatim: $0.name).tag($0.rawValue) }
            }
            .fixedSize()
            Text("Potrzebne tylko, gdy YouTube każe się zalogować. Pobieranie idzie wtedy z Twojego konta, a przy dużej liczbie filmów YouTube może je zablokować.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Zapisuje sam dźwięk jednego filmu i dodaje go do biblioteki. Wymaga: brew install yt-dlp ffmpeg deno")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Pokaż pobrane") { open(model.youTubeFolder) }
        }
        .padding(.horizontal, 10)
    }

    /// Tylko zainstalowane przeglądarki, plus wybrana wcześniej.
    private var browsers: [YouTube.Browser] {
        YouTube.Browser.allCases.filter {
            $0.rawValue == model.library.settings.youTubeBrowser
                || NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil
        }
    }

    private func downloadVideo() {
        guard model.youTubeProgress == nil else { return }
        guard let url = YouTube.address(state.video) else {
            state.status = String(localized: "To nie jest adres filmu na YouTube.")
            return
        }
        (state.video, state.status) = ("", "")
        model.downloadFromYouTube(url)
    }

    private func subscribe() {
        guard let url = Station.address(state.feed) else {
            state.status = String(localized: "To nie jest adres kanału.")
            return
        }
        state.status = String(localized: "Pobieram kanał…")
        Task { @MainActor in
            do {
                try await model.subscribe(url)
                (state.feed, state.status) = ("", "")
                state.podcast = model.library.podcasts.first { $0.url == url }?.id
            } catch { state.status = error.localizedDescription }
        }
    }

    private func download(_ episode: String, of podcast: UUID) {
        state.busy.insert(episode)
        state.status = ""
        Task { @MainActor in
            do { try await model.download(episode, of: podcast) }
            catch { state.status = error.localizedDescription }
            state.busy.remove(episode)
        }
    }

    private func open(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}
