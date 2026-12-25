import PlayerCore
import SwiftUI

final class SoundTab: ObservableObject {
    @Published var selected: String
    init(_ selected: String = "eq") { self.selected = selected }
}

/// Okno „Dźwięk”: korektor, efekty i miksowanie.
struct SoundView: View {
    @ObservedObject var model: PlayerModel
    @StateObject var tab = SoundTab()

    var body: some View {
        VStack(spacing: 0) {
            Picker("Zakładka", selection: $tab.selected) {
                Text("Korektor").tag("eq")
                Text("Efekty").tag("fx")
                Text("Miksowanie").tag("mix")
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 340).padding(.top, 12)
            Group {
                switch tab.selected {
                case "fx": EffectsView(model: model)
                case "mix":
                    Form { MixingOptions(model: model) }
                        .formStyle(.grouped).scrollContentBackground(.hidden)
                default: EqualizerView(model: model)
                }
            }
            .frame(width: 726, height: 310, alignment: .top)
        }
        .skinned(Skin.current(model.library.settings))
    }
}

private struct EffectsView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 32) {
                VStack(spacing: 10) {
                    amount("Echo", \.echo)
                    amount("Pogłos", \.reverb)
                    amount("Chorus", \.chorus)
                    amount("Flanger", \.flanger)
                    amount("Wzmacniacz", \.enhancer)
                }
                VStack(spacing: 10) {
                    row("Bas", value: binding(\.bass), in: 0...12, neutral: 0) { String(format: "+%.0f dB", $0) }
                    row("Tempo", value: ratio(\.tempo), in: -1...1, neutral: 0) { String(format: "%.0f%%", pow(2, $0) * 100) }
                    row("Tonacja", value: binding(\.pitch), in: -12...12, neutral: 0) { String(format: String(localized: "%+.1f półt."), locale: .current, $0) }
                    row("Szybkość", value: ratio(\.speed), in: -1...1, neutral: 0) { String(format: "%.0f%%", pow(2, $0) * 100) }
                    Toggle("Usuń wokal (karaoke)", isOn: $model.library.effects.removeVoice)
                        .toggleStyle(.switch).controlSize(.small)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Text("Tempo zmienia prędkość bez zmiany tonacji, szybkość — jak na płycie winylowej.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Wyłącz wszystkie") { model.library.effects = Effects() }
                    .disabled(model.library.effects == Effects())
            }
        }
        .padding(18)
    }

    private func binding(_ key: WritableKeyPath<Effects, Float>) -> Binding<Double> {
        Binding(get: { Double(model.library.effects[keyPath: key]) },
                set: { model.library.effects[keyPath: key] = Float($0) })
    }

    /// Mnożnik (0,5…2) na skali logarytmicznej, ze 100% pośrodku i „przyciąganiem” do niego.
    private func ratio(_ key: WritableKeyPath<Effects, Float>) -> Binding<Double> {
        Binding(get: { log2(Double(model.library.effects[keyPath: key])) },
                set: { model.library.effects[keyPath: key] = abs($0) < 0.04 ? 1 : Float(pow(2, $0)) })
    }

    private func amount(_ name: LocalizedStringKey, _ key: WritableKeyPath<Effects, Float>) -> some View {
        row(name, value: binding(key), in: 0...1, neutral: 0) { String(format: "%.0f%%", $0 * 100) }
    }

    private func row(_ name: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>, neutral: Double,
                     text: (Double) -> String) -> some View {
        HStack {
            Text(name).frame(width: 84, alignment: .leading)
            Slider(value: value, in: range).controlSize(.small).accessibilityLabel(name)
            // Kliknięcie wartości zeruje efekt.
            Button(text(value.wrappedValue)) { value.wrappedValue = neutral }
                .buttonStyle(.plain).monospacedDigit().frame(width: 66, alignment: .trailing)
                .help("Kliknij, aby wyzerować")
        }
    }
}

/// Wspólne dla okna „Dźwięk” i ustawień.
struct MixingOptions: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        Section("Miksowanie i głośność") {
            Picker("Normalizacja głośności", selection: $model.library.settings.normalization) {
                Text("Wyłączona").tag(Normalization.off)
                Text("ReplayGain — utwór").tag(Normalization.track)
                Text("ReplayGain — album").tag(Normalization.album)
                Text("Wg szczytu").tag(Normalization.peak)
            }
            seconds("Wyciszanie przy starcie, pauzie i stopie", $model.library.settings.fadeSeconds, in: 0...2, step: 0.1)
            seconds("Miksowanie utworów (crossfade)", $model.library.settings.crossfadeSeconds, in: 0...12, step: 1)
            seconds("Przerwa między utworami", $model.library.settings.gapSeconds, in: 0...10, step: 1)
                .disabled(model.library.settings.crossfadeSeconds > 0)
            Toggle("Usuwaj ciszę na początku i końcu (od następnego utworu)", isOn: $model.library.settings.trimSilence)
        }
    }

    private func seconds(_ name: LocalizedStringKey, _ value: Binding<Double>, in range: ClosedRange<Double>, step: Double) -> some View {
        LabeledContent(name) {
            HStack {
                Slider(value: Binding(get: { value.wrappedValue },
                                      set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range)
                    .frame(width: 150).controlSize(.small).accessibilityLabel(name)
                Text(value.wrappedValue == 0 ? String(localized: "wył.") : String(format: step < 1 ? "%.1f s" : "%.0f s", locale: .current, value.wrappedValue))
                    .monospacedDigit().frame(width: 42, alignment: .trailing)
            }
        }
    }
}
