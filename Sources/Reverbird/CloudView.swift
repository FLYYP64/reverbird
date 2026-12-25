import PlayerCore
import SwiftUI

private final class CloudState: ObservableObject {
    @Published var server: CloudServer?
    @Published var path: [URL] = []                 // od katalogu głównego do bieżącego
    @Published var entries: [WebDAV.Entry] = []
    @Published var selection: Set<URL> = []
    @Published var status = ""
    @Published var busy = false
    @Published var name = ""
    @Published var address = ""
    @Published var user = ""
    @Published var password = ""
}

struct CloudView: View {
    @ObservedObject var model: PlayerModel
    @StateObject private var state = CloudState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.server == nil { accounts } else { browser }
            if !state.status.isEmpty { Text(state.status).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10)
    }

    private var accounts: some View {
        Form {
            Section("Google Drive, Dropbox, OneDrive, iCloud") {
                let folders = CloudFolders.detected()
                if folders.isEmpty {
                    Text("Zainstaluj program synchronizacji swojej chmury — jego folder pojawi się tutaj.")
                        .foregroundStyle(.secondary)
                }
                ForEach(folders, id: \.self) { folder in
                    LabeledContent(folder.lastPathComponent.replacingOccurrences(of: "com~apple~CloudDocs", with: "iCloud Drive")) {
                        Button("Wybierz folder z muzyką…") { choose(in: folder) }
                    }
                }
            }
            Section("Serwery WebDAV (Nextcloud, ownCloud, NAS)") {
                ForEach(model.library.servers) { server in
                    LabeledContent(server.name) {
                        Button("Przeglądaj") { open(server) }
                        Button("Usuń") { model.removeServer(server.id) }
                    }
                }
                TextField("Nazwa", text: $state.name)
                TextField("Adres (https://…)", text: $state.address)
                TextField("Użytkownik", text: $state.user)
                SecureField("Hasło", text: $state.password)
                Button("Dodaj serwer") { add() }.disabled(state.address.isEmpty)
                if state.address.lowercased().hasPrefix("http://") {
                    Text("Adres bez „https” wysyła hasło otwartym tekstem.").font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var browser: some View {
        VStack(alignment: .leading) {
            HStack {
                Button("Wstecz") { back() }
                Text(state.path.last?.path ?? "").lineLimit(1).truncationMode(.head)
                Spacer()
                if state.busy { ProgressView().controlSize(.small) }
                Button("Pobierz i odtwórz") { play() }
                    .disabled(state.busy || !state.entries.contains { !$0.isFolder })
            }
            List(state.entries, selection: $state.selection) { entry in
                HStack {
                    Image(systemName: entry.isFolder ? "folder" : "music.note")
                    Text(entry.name).lineLimit(1)
                    Spacer()
                    if entry.isFolder { Button("Otwórz") { load(state.path + [entry.url]) } }
                    else { Text(ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file)).foregroundStyle(.secondary) }
                }
                .tag(entry.url)
            }
        }
    }

    private func choose(in folder: URL) {
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            model.addFolders(panel.urls)
            state.status = String(localized: "Dodano do biblioteki (⌘L).")
        }
    }

    private func add() {
        var text = state.address.trimmingCharacters(in: .whitespaces)
        if !text.contains("://") { text = "https://" + text }
        if !text.hasSuffix("/") { text += "/" }
        guard let url = Station.address(text) else {
            state.status = String(localized: "To nie jest adres serwera.")
            return
        }
        model.addServer(CloudServer(name: state.name.isEmpty ? url.host ?? "WebDAV" : state.name, url: url, user: state.user),
                        password: state.password)
        (state.name, state.address, state.user, state.password, state.status) = ("", "", "", "", "")
    }

    private func open(_ server: CloudServer) {
        state.server = server
        state.entries = []
        load([server.url])
    }

    private func back() {
        if state.path.count > 1 { load(Array(state.path.dropLast())) }
        else { (state.server, state.status) = (nil, "") }
    }

    private func load(_ path: [URL]) {
        guard let server = state.server, let url = path.last else { return }
        state.path = path
        state.selection = []
        state.busy = true
        state.status = ""
        Task { @MainActor in
            do { state.entries = try await WebDAV.list(url, user: server.user, password: model.password(of: server)) }
            catch { state.entries = []; state.status = error.localizedDescription }
            state.busy = false
        }
    }

    /// Zaznaczone pliki, a bez zaznaczenia wszystkie z tego folderu.
    private func play() {
        guard let server = state.server else { return }
        let files = state.entries.filter { !$0.isFolder && (state.selection.isEmpty || state.selection.contains($0.url)) }
        state.busy = true
        state.status = String(localized: "Pobieram pliki: \(files.count)…")
        Task { @MainActor in
            do {
                let saved = try await model.fetch(files, from: server, password: model.password(of: server))
                model.play(AudioFiles.tracks(saved), named: server.name, origin: "cloud:\(server.id.uuidString)", from: 0)
                state.status = ""
            } catch { state.status = error.localizedDescription }
            state.busy = false
        }
    }
}
