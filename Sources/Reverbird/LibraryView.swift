import PlayerCore
import SwiftUI

enum LibrarySection: Hashable {
    case all, bookmarks
    case smart(UUID)
}

final class LibraryState: ObservableObject {
    @Published var section: LibrarySection? = .all
    @Published var search = ""
    @Published var onlySuspect = false
    @Published var selection: Set<UUID> = []
    @Published var order: [KeyPathComparator<Track>] = []
    @Published var editing: SmartPlaylist?
}

struct LibraryView: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var media: MediaLibrary
    @StateObject private var state = LibraryState()
    @StateObject private var tools = TrackTools()

    private var skin: Skin { Skin.current(model.library.settings) }

    private var smart: SmartPlaylist? {
        guard case .smart(let id) = state.section else { return nil }
        return model.library.smart.first { $0.id == id }
    }

    private var tracks: [Track] {
        var found = smart.map { model.tracks(of: $0) } ?? media.items.map(\.track)
        let query = state.search.lowercased()
        if !query.isEmpty {
            found = found.filter {
                "\($0.display) \($0.album) \($0.genre)".range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
        if state.onlySuspect { found = found.filter { [.suspect, .uncertain].contains(model.losslessCheck($0)?.verdict) } }
        return state.order.isEmpty ? found : found.sorted(using: state.order)
    }

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 170, ideal: 200)
        } detail: {
            if state.section == .bookmarks { bookmarks } else { table }
        }
        .frame(minWidth: 760, minHeight: 440)
        .skinned(skin)
        .trackTools($tools, job: tools.job, model: model)
        .sheet(item: $state.editing) { smart in
            SmartEditor(smart: smart) { result in
                if let i = model.library.smart.firstIndex(where: { $0.id == result.id }) { model.library.smart[i] = result }
                else { model.library.smart.append(result) }
                state.section = .smart(result.id)
            }
        }
    }

    private var sidebar: some View {
        List(selection: $state.section) {
            Label("Cała biblioteka", systemImage: "music.note.house").tag(LibrarySection.all)
            Label("Zakładki", systemImage: "bookmark").tag(LibrarySection.bookmarks)
            Section("Inteligentne playlisty") {
                ForEach(model.library.smart) { item in
                    Label(item.name, systemImage: "wand.and.stars")
                        .tag(LibrarySection.smart(item.id))
                        .contextMenu {
                            Button("Edytuj…") { state.editing = item }
                            Button("Usuń") { model.library.smart.removeAll { $0.id == item.id } }
                        }
                }
                Button { state.editing = SmartPlaylist(name: String(localized: "Nowa lista"), rules: [Rule(.artist, .contains, "")]) } label: {
                    Label("Nowa…", systemImage: "plus")
                }.buttonStyle(.plain)
            }
            Section("Foldery") {
                ForEach(model.library.folders, id: \.self) { folder in
                    Label(folder.lastPathComponent, systemImage: "folder")
                        .help(folder.path)
                        .contextMenu { Button("Usuń z biblioteki (pliki zostają)") { model.removeFolder(folder) } }
                }
                Button { chooseFolders() } label: { Label("Dodaj folder…", systemImage: "plus") }.buttonStyle(.plain)
            }
        }
    }

    private var table: some View {
        let shown = tracks
        return VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Szukaj", text: $state.search).textFieldStyle(.plain)
                if let smart { Button("Edytuj reguły…") { state.editing = smart } }
                Toggle("Tylko podejrzane", isOn: $state.onlySuspect)
                    .help("Pliki bezstratne, które wyglądają na przerobione z MP3. Sprawdzisz je z menu pod prawym przyciskiem.")
                Button("Odtwórz wszystko") { play(shown, from: 0) }.disabled(shown.isEmpty)
                Button("Odśwież") { model.rescan() }.disabled(model.library.folders.isEmpty)
            }
            .padding(8)
            Table(shown, selection: $state.selection, sortOrder: $state.order) {
                TableColumn("Tytuł", value: \.title)
                TableColumn("Wykonawca", value: \.artist)
                TableColumn("Album", value: \.album)
                TableColumn("Gatunek", value: \.genre).width(ideal: 80)
                TableColumn("Czas", value: \.duration) { Text(clock($0.duration)).monospacedDigit() }.width(55)
                TableColumn("Jakość") { track in
                    if let check = model.losslessCheck(track) { LosslessMark(check: check) }
                }.width(50)
                TableColumn("Ocena") { track in
                    Stars(rating: model.rating(track), color: skin.accent) { model.setRating($0, for: track) }
                }.width(90)
            }
            .contextMenu(forSelectionType: UUID.self) { ids in
                if !ids.isEmpty {
                    Button("Odtwórz") { playSelected(shown, ids) }
                    Button("Dodaj do bieżącej playlisty") { model.addToPlaylist(shown.filter { ids.contains($0.id) }) }
                    Divider()
                    Button("Edytuj tagi…") { tools.editTags(shown.filter { ids.contains($0.id) }) }
                    Button("Konwertuj…") { tools.convert(shown.filter { ids.contains($0.id) }) }
                    LosslessButton(model: model) { shown.filter { ids.contains($0.id) } }
                }
            } primaryAction: { ids in
                playSelected(shown, ids)
            }
            HStack {
                Text(media.scanning ?? (model.library.folders.isEmpty ? String(localized: "Dodaj folder z muzyką, żeby zbudować bibliotekę.") : model.message ?? ""))
                Spacer()
                Text("\(shown.count) utw. · \(clock(shown.reduce(0) { $0 + $1.duration }))")
            }
            .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 5)
        }
    }

    private var bookmarks: some View {
        List {
            if model.library.bookmarks.isEmpty {
                Text("Brak zakładek. Podczas słuchania naciśnij ⌘B.").foregroundStyle(.secondary)
            }
            ForEach(model.library.bookmarks) { mark in
                HStack {
                    Image(systemName: "bookmark.fill").foregroundStyle(skin.accent)
                    Text(mark.track.display).lineLimit(1)
                    Text(clock(mark.position)).monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    Button("Odtwórz") { model.play(mark) }
                    Button { model.removeBookmark(mark.id) } label: { Image(systemName: "trash") }.help("Usuń zakładkę")
                }
            }
        }
    }

    private func play(_ tracks: [Track], from index: Int) {
        let name = smart?.name ?? String(localized: "Biblioteka")
        model.play(tracks, named: name, origin: smart?.id.uuidString ?? "library", from: index)
    }

    private func playSelected(_ shown: [Track], _ ids: Set<UUID>) {
        if let index = shown.firstIndex(where: { ids.contains($0.id) }) { play(shown, from: index) }
    }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { model.addFolders(panel.urls) }
    }
}

/// Pięć gwiazdek; kliknięcie bieżącej oceny ją kasuje.
struct Stars: View {
    let rating: Int
    let color: Color
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { n in
                Image(systemName: n <= rating ? "star.fill" : "star")
                    .font(.caption2)
                    .foregroundStyle(n <= rating ? color : Color.secondary)
                    .contentShape(Rectangle())
                    .onTapGesture { set(n == rating ? 0 : n) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Ocena \(rating) z 5")
    }
}

private final class Draft: ObservableObject {
    @Published var smart: SmartPlaylist
    init(_ smart: SmartPlaylist) { self.smart = smart }
}

struct SmartEditor: View {
    @StateObject private var draft: Draft
    let save: (SmartPlaylist) -> Void
    @Environment(\.dismiss) private var dismiss

    init(smart: SmartPlaylist, save: @escaping (SmartPlaylist) -> Void) {
        _draft = StateObject(wrappedValue: Draft(smart))
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Nazwa", text: $draft.smart.name)
            Picker("Pasują utwory, które spełniają", selection: $draft.smart.matchAll) {
                Text("wszystkie reguły").tag(true)
                Text("dowolną regułę").tag(false)
            }
            ForEach($draft.smart.rules) { $rule in
                HStack {
                    Picker("", selection: $rule.field) {
                        ForEach(RuleField.allCases, id: \.self) { Text(name(of: $0)).tag($0) }
                    }.labelsHidden().frame(width: 150)
                    Picker("", selection: $rule.op) {
                        ForEach(ops(rule.field), id: \.self) { Text(name(of: $0)).tag($0) }
                    }.labelsHidden().frame(width: 140)
                    TextField(rule.field.isNumber ? "liczba" : "tekst", text: $rule.value)
                    Button { draft.smart.rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain)
                }
                .onChange(of: rule.field) { _, field in
                    if !ops(field).contains(rule.op) { rule.op = ops(field)[0] }
                }
            }
            Button("Dodaj regułę") { draft.smart.rules.append(Rule(.genre, .contains, "")) }
            Picker("Kolejność", selection: $draft.smart.sort) {
                ForEach(SmartSort.allCases, id: \.self) { Text(name(of: $0)).tag($0) }
            }
            Stepper(draft.smart.limit == 0 ? "Bez limitu utworów" : "Najwyżej \(draft.smart.limit) utworów",
                    value: $draft.smart.limit, in: 0...1000, step: 10)
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Zapisz") { save(draft.smart); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(draft.smart.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    private func ops(_ field: RuleField) -> [RuleOp] {
        field.isNumber ? [.atLeast, .atMost, .equals] : [.contains, .notContains, .equals]
    }

    private func name(of field: RuleField) -> String {
        switch field {
        case .title: String(localized: "Tytuł")
        case .artist: String(localized: "Wykonawca")
        case .album: String(localized: "Album")
        case .genre: String(localized: "Gatunek")
        case .year: String(localized: "Rok")
        case .path: String(localized: "Ścieżka pliku")
        case .duration: String(localized: "Czas (sekundy)")
        case .rating: String(localized: "Ocena (0–5)")
        case .playCount: String(localized: "Liczba odtworzeń")
        case .addedDays: String(localized: "Dodano (dni temu)")
        case .playedDays: String(localized: "Grano (dni temu)")
        }
    }

    private func name(of op: RuleOp) -> String {
        switch op {
        case .contains: String(localized: "zawiera")
        case .notContains: String(localized: "nie zawiera")
        case .equals: String(localized: "jest równe")
        case .atLeast: String(localized: "co najmniej")
        case .atMost: String(localized: "najwyżej")
        }
    }

    private func name(of sort: SmartSort) -> String {
        switch sort {
        case .artist: String(localized: "Wg wykonawcy")
        case .title: String(localized: "Wg tytułu")
        case .added: String(localized: "Ostatnio dodane najpierw")
        case .rating: String(localized: "Najwyżej oceniane najpierw")
        case .playCount: String(localized: "Najczęściej grane najpierw")
        case .random: String(localized: "Losowo")
        }
    }
}
