import PlayerCore
import SwiftUI

private final class ServiceForm: ObservableObject {
    @Published var values: [String: String] = [:]
    @Published var pending: [ScrobbleService: String] = [:]     // token czekający na zatwierdzenie
    @Published var status = ""
    @Published var revision = 0                                 // pęk kluczy nie powiadamia o zmianach
}

/// Zakładka ustawień ze scrobblingiem. Sekrety idą prosto do pęku kluczy.
struct ServicesView: View {
    let model: PlayerModel
    @StateObject private var form = ServiceForm()

    private var secrets: SecretStore { model.scrobbler.secrets }

    var body: some View {
        Group {
            Section("ListenBrainz") {
                if secrets["listenbrainz.token"] != nil {
                    connected("ListenBrainz", ["listenbrainz.token"])
                } else {
                    SecureField("Token użytkownika", text: field("listenbrainz.token"))
                    Button("Zapisz") { store("listenbrainz.token") }
                    Link("Skąd wziąć token", destination: URL(string: "https://listenbrainz.org/settings/")!)
                }
            }
            account(.lastfm, keys: URL(string: "https://www.last.fm/api/account/create")!)
            account(.librefm, keys: nil)
            if !form.status.isEmpty { Text(form.status).font(.caption).foregroundStyle(.secondary) }
        }
        .id(form.revision)
    }

    private func account(_ service: ScrobbleService, keys: URL?) -> some View {
        let name = service.rawValue
        return Section(service.name) {
            if secrets["\(name).session"] != nil {
                connected(service.name, ["\(name).session", "\(name).key", "\(name).secret"])
            } else {
                TextField("Klucz API", text: field("\(name).key"))
                SecureField("Sekret API", text: field("\(name).secret"))
                HStack {
                    Button("1. Otwórz stronę zgody") { authorize(service) }
                    Button("2. Zakończ łączenie") { finish(service) }.disabled(form.pending[service] == nil)
                }
                if let keys { Link("Załóż klucz API", destination: keys) }
                else { Text("Libre.fm przyjmuje dowolny klucz i sekret (32 znaki).").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func connected(_ name: String, _ keys: [String]) -> some View {
        LabeledContent("Połączono — odsłuchy są wysyłane") {
            Button("Rozłącz") {
                keys.forEach { secrets[$0] = nil }
                form.revision += 1
            }
        }
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { form.values[key] ?? "" }, set: { form.values[key] = $0 })
    }

    private func store(_ key: String) {
        let value = (form.values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        secrets[key] = value
        form.values[key] = ""
        form.revision += 1
    }

    private func authorize(_ service: ScrobbleService) {
        let name = service.rawValue
        for key in ["\(name).key", "\(name).secret"] {
            let value = (form.values[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { secrets[key] = value }
        }
        Task { @MainActor in
            do {
                let request = try await model.scrobbler.authorization(service)
                form.pending[service] = request.token
                NSWorkspace.shared.open(request.page)
                form.status = String(localized: "Zatwierdź dostęp w przeglądarce, potem kliknij „2. Zakończ łączenie”.")
            } catch { form.status = error.localizedDescription }
        }
    }

    private func finish(_ service: ScrobbleService) {
        guard let token = form.pending[service] else { return }
        Task { @MainActor in
            do {
                try await model.scrobbler.finishAuthorization(service, token: token)
                form.status = ""
                form.revision += 1
            } catch { form.status = error.localizedDescription }
        }
    }
}
