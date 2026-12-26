import PlayerCore
import SwiftUI

final class SettingsTab: ObservableObject {
    @Published var selected: String
    init(_ selected: String = "general") { self.selected = selected }
}

/// Wybór języka zapisuje się w ustawieniach systemowych programu i działa po restarcie.
private final class Language: ObservableObject {
    @Published var code = (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"]
                            as? [String])?.first ?? ""
    @Published var changed = false

    func set(_ new: String) {
        code = new
        changed = true
        if new.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([new], forKey: "AppleLanguages") }
    }
}

struct SettingsView: View {
    @ObservedObject var model: PlayerModel
    @StateObject var tab = SettingsTab()
    @Environment(\.openWindow) private var openWindow
    @StateObject private var language = Language()

    var body: some View {
        TabView(selection: $tab.selected) {
            page("Ogólne", "gearshape", "general") {
                Toggle("Zamknięcie okna kończy program", isOn: $model.library.settings.quitOnWindowClose)
                Toggle("Przy starcie wróć do ostatniego utworu i miejsca", isOn: $model.library.settings.resumeOnStart)
                Picker("Język", selection: Binding(get: { language.code }, set: { language.set($0) })) {
                    Text("Jak w systemie").tag("")
                    Text(verbatim: "Polski").tag("pl")
                    Text(verbatim: "English").tag("en")
                }
                if language.changed {
                    Text("Zmiana języka zadziała po ponownym uruchomieniu programu.").font(.caption).foregroundStyle(.secondary)
                }
            }
            page("Odtwarzanie", "play.circle", "playback") {
                Toggle("Zacznij grać po dodaniu plików, gdy nic nie gra", isOn: $model.library.settings.autoPlayAdded)
                Picker("Przewijanie skrótem o", selection: $model.library.settings.seekStep) {
                    ForEach([2, 5, 10, 30], id: \.self) { Text("\($0) s").tag($0) }
                }
                MixingOptions(model: model)
            }
            page("Playlisty", "music.note.list", "lists") {
                Toggle("Nie dodawaj pliku, który już jest na liście", isOn: $model.library.settings.skipDuplicates)
                Toggle("Numeruj utwory", isOn: $model.library.settings.showNumbers)
                Toggle("Dwa wiersze na utwór", isOn: $model.library.settings.twoLineRows)
            }
            page("Wygląd", "paintpalette", "looks") {
                LabeledContent("Skórka") { skins }
                ColorPicker("Kolor akcentu", selection: Binding(
                    get: { Skin.current(model.library.settings).accent },
                    set: { model.library.settings.accent = $0.hexString }), supportsOpacity: false)
                Button("Przywróć kolor skórki") { model.library.settings.accent = "" }
                    .disabled(model.library.settings.accent.isEmpty)
                Toggle("Pokazuj widmo", isOn: $model.library.settings.showSpectrum)
            }
            page("Korektor", "slider.vertical.3", "eq") {
                Toggle("Korektor włączony", isOn: Binding(get: { model.library.eqEnabled },
                                                          set: { model.setEQ(gains: model.library.eqGains, enabled: $0) }))
                Button("Otwórz korektor i efekty") { openWindow(id: "sound") }
                LabeledContent("Własne presety") {
                    VStack(alignment: .trailing) {
                        if model.library.userPresets.isEmpty { Text("brak").foregroundStyle(.secondary) }
                        ForEach(model.library.userPresets, id: \.name) { preset in
                            HStack {
                                Text(preset.name)
                                Button("Usuń") { model.deletePreset(preset.name) }
                            }
                        }
                    }
                }
            }
            page("Wtyczki", "puzzlepiece.extension", "plugins") {
                PluginsView(model: model)
            }
            page("Serwisy", "network", "services") {
                ServicesView(model: model)
            }
            page("Skróty", "keyboard", "keys") {
                Toggle("Skróty globalne (działają też, gdy program jest w tle)", isOn: $model.library.settings.globalHotkeys)
                if model.library.settings.globalHotkeys {
                    ForEach(Hotkeys.list, id: \.keys) { key in
                        LabeledContent(LocalizedStringKey(key.title), value: key.keys)
                    }
                }
                ForEach([("Odtwarzaj / pauza", "spacja lub ⌘P"), ("Stop", "⌘."), ("Następny / poprzedni", "⌘→ / ⌘←"),
                         ("Przewiń w przód / w tył", "⌥→ / ⌥←"), ("Głośniej / ciszej", "⌘↑ / ⌘↓"),
                         ("Dodaj pliki", "⌘O"), ("Nowa playlista", "⌘T"), ("Korektor i efekty", "⌘E"), ("Ustawienia", "⌘,"),
                         ("Biblioteka", "⌘L"), ("Do kolejki", "⌘D"), ("Dodaj zakładkę", "⌘B"), ("Radio i podcasty", "⌘R"), ("Harmonogram", "⌘U"),
                         ("Usuń z listy", "Delete")], id: \.0) { name, keys in
                    LabeledContent(LocalizedStringKey(name)) { Text(LocalizedStringKey(keys)) }
                }
            }
        }
        .frame(width: 560, height: 460)
    }

    private var skins: some View {
        HStack(spacing: 10) {
            ForEach(Skin.all) { skin in
                Button { model.library.settings.skin = skin.id } label: {
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(LinearGradient(colors: skin.panel, startPoint: .top, endPoint: .bottom))
                            .overlay(Circle().fill(skin.accent).frame(width: 16))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(
                                model.library.settings.skin == skin.id ? Color.accentColor : .gray.opacity(0.4),
                                lineWidth: model.library.settings.skin == skin.id ? 3 : 1))
                            .frame(width: 58, height: 40)
                        Text(LocalizedStringKey(skin.name)).font(.caption)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func page(_ title: LocalizedStringKey, _ icon: String, _ id: String,
                      @ViewBuilder content: () -> some View) -> some View {
        Form { content() }
            .formStyle(.grouped)
            .tabItem { Label(title, systemImage: icon) }
            .tag(id)
    }
}
