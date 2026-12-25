import PlayerCore
import SwiftUI

func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded(.down))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                     : String(format: "%02d:%02d", s / 60, s % 60)
}

/// Górna część okna: okładka, dane utworu, widmo, pasek postępu, przyciski.
struct PlayerPanel: View {
    @ObservedObject var model: PlayerModel
    @Environment(\.openWindow) private var openWindow

    private var skin: Skin { Skin.current(model.library.settings) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                cover
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.current?.title ?? String(localized: "Przeciągnij tu muzykę"))
                        .font(.headline).lineLimit(1)
                    Text(model.current?.artist ?? " ").opacity(0.7).lineLimit(1)
                    Text(model.info.isEmpty ? " " : model.info)
                        .font(.caption.monospaced()).foregroundStyle(skin.accent).lineLimit(1)
                    if model.library.settings.showSpectrum {
                        SpectrumView(meters: model.meters, color: skin.accent).frame(height: 30)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(skin.ink)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(skin.display, in: RoundedRectangle(cornerRadius: 6))
            }
            ProgressRow(model: model, meters: model.meters)
            controls
        }
        .padding(12)
        .background(LinearGradient(colors: skin.panel, startPoint: .top, endPoint: .bottom))
    }

    private var cover: some View {
        Group {
            if let data = model.artwork, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .frame(width: 92, height: 92)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var controls: some View {
        HStack(spacing: 14) {
            button("backward.fill", "Poprzedni") { model.previous() }
            button(model.isPlaying ? "pause.fill" : "play.fill", "Odtwarzaj / pauza") { model.togglePlay() }
            button("forward.fill", "Następny") { model.next() }
            button("stop.fill", "Stop") { model.stop() }
            Divider().frame(height: 16)
            button("shuffle", "Losowo", on: model.library.shuffle) { model.toggleShuffle() }
            button(model.library.repeatMode == .one ? "repeat.1" : "repeat", "Powtarzanie",
                   on: model.library.repeatMode != .off) { model.cycleRepeat() }
            button("slider.vertical.3", "Korektor i efekty",
                   on: model.library.eqEnabled || model.library.effects != Effects()) { openWindow(id: "sound") }
            button("books.vertical", "Biblioteka") { openWindow(id: "library") }
            button("antenna.radiowaves.left.and.right", "Radio i podcasty") { openWindow(id: "online") }
            if model.current?.isStream == true && model.isPlaying {
                button(model.isRecording ? "stop.circle.fill" : "record.circle", "Nagrywanie", on: model.isRecording) {
                    model.toggleRecording()
                }
            }
            SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.plain).help("Ustawienia")
            Spacer()
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(model.library.volume) },
                                  set: { model.setVolume(Float($0)) }), in: 0...1)
                .frame(width: 90).controlSize(.small)
        }
    }

    private func button(_ icon: String, _ help: LocalizedStringKey, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? skin.accent : Color.primary)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct ProgressRow: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var meters: Meters

    var body: some View {
        HStack(spacing: 8) {
            Text(clock(meters.position))
            Slider(value: Binding(get: { min(meters.position, max(model.duration, 0.1)) },
                                  set: { model.seek(to: $0) }), in: 0...max(model.duration, 0.1))
                .controlSize(.small)
                .disabled(model.current == nil)
            Text(clock(model.duration))
        }
        .font(.caption.monospacedDigit())
    }
}

private struct SpectrumView: View {
    @ObservedObject var meters: Meters
    let color: Color

    var body: some View {
        Canvas { context, size in
            let width = size.width / CGFloat(meters.levels.count)
            for (i, level) in meters.levels.enumerated() {
                let height = max(CGFloat(level) * size.height, 1)
                let bar = CGRect(x: CGFloat(i) * width, y: size.height - height, width: width - 1.5, height: height)
                context.fill(Path(bar), with: .color(color.opacity(0.85)))
            }
        }
    }
}
