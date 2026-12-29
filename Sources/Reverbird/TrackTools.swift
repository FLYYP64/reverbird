import PlayerCore
import SwiftUI

/// Arkusze „Edytuj tagi” i „Konwertuj”, wspólne dla playlisty i biblioteki.
final class TrackTools: ObservableObject {
    struct Job: Identifiable {
        enum Kind { case tags, convert }
        let id = UUID()
        let kind: Kind
        let tracks: [Track]
    }
    @Published var job: Job?

    func editTags(_ tracks: [Track]) {
        let tracks = tracks.filter { !$0.isStream }
        if !tracks.isEmpty { job = Job(kind: .tags, tracks: tracks) }
    }
    func convert(_ tracks: [Track]) {
        let tracks = tracks.filter { !$0.isStream }
        if !tracks.isEmpty { job = Job(kind: .convert, tracks: tracks) }
    }
}

extension View {
    func trackTools(_ tools: ObservedObject<TrackTools>.Wrapper, job: TrackTools.Job?, model: PlayerModel) -> some View {
        sheet(item: tools.job) { job in
            switch job.kind {
            case .tags: TagSheet(model: model, tracks: job.tracks)
            case .convert: ConvertSheet(tracks: job.tracks)
            }
        }
    }
}

/// Wynik sprawdzenia, czy plik jest naprawdę bezstratny; pełne wyjaśnienie po najechaniu.
struct LosslessMark: View {
    let check: LosslessCheck

    var body: some View {
        let at = ((check.cutoff ?? 0) / 1000).formatted(.number.precision(.fractionLength(1)))
        switch check.verdict {
        case .suspect:
            mark("exclamationmark.triangle.fill", .orange,
                 String(localized: "Wygląda na przerobiony z pliku stratnego (np. MP3): dźwięk urywa się przy \(at) kHz."))
        case .uncertain:
            mark("questionmark.circle", .yellow,
                 String(localized: "Może pochodzić z MP3 320 lub Opus: dźwięk urywa się przy \(at) kHz. Niektóre prawdziwe płyty też tak mają."))
        case .clean:
            mark("checkmark.seal", .secondary, String(localized: "Brak śladów kompresji stratnej."))
        case .unknown:
            mark("minus.circle", .secondary, String(localized: "Za mało wysokich tonów, żeby to ocenić."))
        }
    }

    private func mark(_ icon: String, _ color: Color, _ text: String) -> some View {
        Image(systemName: icon).foregroundStyle(color).help(text).accessibilityLabel(text)
    }
}

/// Pozycja menu wspólna dla playlisty i biblioteki.
struct LosslessButton: View {
    let model: PlayerModel
    let tracks: () -> [Track]

    var body: some View {
        if model.isChecking { Button("Przerwij sprawdzanie jakości") { model.cancelLosslessCheck() } }
        else { Button("Sprawdź, czy naprawdę bezstratny") { model.checkLossless(tracks()) } }
    }
}

private final class TagForm: ObservableObject {
    @Published var values: [TagField: String] = [:]
    @Published var original: [TagField: String] = [:]
    @Published var mixed: Set<TagField> = []
    @Published var error: String?
    @Published var busy = true
}

private struct TagSheet: View {
    let model: PlayerModel
    let tracks: [Track]
    @StateObject private var form = TagForm()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tracks.count == 1 ? tracks[0].url.lastPathComponent : String(localized: "Zaznaczone pliki: \(tracks.count)"))
                .font(.headline).lineLimit(1)
            Form {
                ForEach(TagField.allCases, id: \.self) { field in
                    TextField(name(field), text: Binding(get: { form.values[field] ?? "" }, set: { form.values[field] = $0 }),
                              prompt: Text(form.mixed.contains(field) ? "różne — zostaną bez zmian" : ""))
                }
            }
            .disabled(form.busy)
            if let error = form.error { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                if form.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zapisz") { save() }.keyboardShortcut(.defaultAction).disabled(form.busy)
            }
        }
        .padding(16)
        .frame(width: 460)
        .task { await load() }
    }

    private func load() async {
        let urls = tracks.map(\.url)
        let all = await Task.detached { urls.compactMap { try? TagEditor.read($0) } }.value
        for field in TagField.allCases {
            let found = Set(all.map { $0[field] ?? "" })
            if found.count == 1 { form.original[field] = found.first } else { form.mixed.insert(field) }
        }
        form.values = form.original
        form.busy = false
    }

    private func save() {
        // Zapisujemy tylko to, co faktycznie zmieniono.
        let changes = form.values.filter { $0.value != (form.original[$0.key] ?? "") }
        form.busy = true
        form.error = nil
        Task {
            var failed: [String] = [], seen: Set<URL> = []
            for track in tracks where seen.insert(track.url).inserted {
                do { try await model.writeTags(changes, to: track) }
                catch { failed.append("\(track.url.lastPathComponent): \(error.localizedDescription)") }
            }
            form.busy = false
            if failed.isEmpty { dismiss() } else { form.error = failed.prefix(3).joined(separator: "\n") }
        }
    }

    private func name(_ field: TagField) -> String {
        switch field {
        case .title: String(localized: "Tytuł")
        case .artist: String(localized: "Wykonawca")
        case .album: String(localized: "Album")
        case .albumArtist: String(localized: "Wykonawca albumu")
        case .genre: String(localized: "Gatunek")
        case .year: String(localized: "Rok")
        case .number: String(localized: "Numer ścieżki")
        case .comment: String(localized: "Komentarz")
        }
    }
}

private final class ConvertForm: ObservableObject {
    @Published var format = AudioFormat.mp3
    @Published var bitrate = 192
    @Published var folder = UserDefaults.standard.url(forKey: "convertFolder")
        ?? FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Reverbird")
    @Published var status = ""
    @Published var running = false
    var task: Task<Void, Never>?
}

private struct ConvertSheet: View {
    let tracks: [Track]
    @StateObject private var form = ConvertForm()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Konwersja: \(tracks.count) utw.").font(.headline)
            Form {
                Picker("Format", selection: $form.format) {
                    ForEach(AudioFormat.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) }
                }
                if form.format.isLossy {
                    Picker("Jakość", selection: $form.bitrate) {
                        ForEach([96, 128, 192, 256, 320], id: \.self) { Text("\($0) kb/s").tag($0) }
                    }
                }
                LabeledContent("Zapisz w") {
                    HStack {
                        Text(form.folder.path).lineLimit(1).truncationMode(.middle)
                        Button("Wybierz…") { chooseFolder() }
                    }
                }
            }
            .disabled(form.running)
            Text(form.status).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            HStack {
                if form.running { ProgressView().controlSize(.small) }
                Spacer()
                Button("Pokaż w Finderze") { NSWorkspace.shared.open(form.folder) }
                    .disabled(!FileManager.default.fileExists(atPath: form.folder.path))
                Button(form.running ? "Przerwij" : "Zamknij") {
                    if form.running { form.task?.cancel() } else { dismiss() }
                }.keyboardShortcut(.cancelAction)
                Button("Konwertuj") { start() }.keyboardShortcut(.defaultAction).disabled(form.running)
            }
        }
        .padding(16)
        .frame(width: 500)
    }

    private func start() {
        let options = ConvertOptions(format: form.format, bitrate: form.bitrate, folder: form.folder)
        form.running = true
        form.task = Task { @MainActor in
            var done = 0, failed: [String] = []
            for (index, track) in tracks.enumerated() {
                if Task.isCancelled { break }
                form.status = String(localized: "\(index + 1) z \(tracks.count): \(track.display)")
                do { try await Converter.convert(track, options: options); done += 1 }
                catch { failed.append("\(track.url.lastPathComponent): \(error.localizedDescription)") }
            }
            form.status = String(localized: "Gotowe: \(done) z \(tracks.count).")
                + failed.prefix(2).map { "\n" + $0 }.joined()
            form.running = false
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            form.folder = url
            UserDefaults.standard.set(url, forKey: "convertFolder")
        }
    }
}
