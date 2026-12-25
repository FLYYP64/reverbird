import PlayerCore
import SwiftUI

/// Zakładka korektora: przedwzmacniacz, 20 pasm z krzywą, balans, presety.
struct EqualizerView: View {
    @ObservedObject var model: PlayerModel

    private var skin: Skin { Skin.current(model.library.settings) }
    private let columnWidth: CGFloat = 32
    private let sliderHeight: CGFloat = 170

    var body: some View {
        VStack(spacing: 10) {
            header
            HStack(alignment: .top, spacing: 0) {
                column(String(localized: "Wzm."), value: Binding(get: { Double(model.library.preamp) },
                                             set: { model.setPreamp(Float($0)) }))
                scale
                HStack(spacing: 0) {
                    ForEach(EQ.frequencies.indices, id: \.self) { band($0) }
                }
                .background(alignment: .top) { curve }
            }
            .opacity(model.library.eqEnabled ? 1 : 0.4)
            balance
        }
        .padding(14)
    }

    private var header: some View {
        HStack {
            Toggle("Włączony", isOn: Binding(get: { model.library.eqEnabled },
                                             set: { model.setEQ(gains: model.library.eqGains, enabled: $0) }))
                .toggleStyle(.switch).controlSize(.small)
            Spacer()
            Menu("Presety") {
                ForEach(EQ.presets, id: \.name) { preset in Button(LocalizedStringKey(preset.name)) { model.apply(preset) } }
                if !model.library.userPresets.isEmpty {
                    Divider()
                    ForEach(model.library.userPresets, id: \.name) { preset in Button(preset.name) { model.apply(preset) } }
                }
            }.fixedSize()
            Button("Zapisz…") { if let name = prompt(String(localized: "Nazwa presetu")) { model.savePreset(name) } }
            Button("Zeruj") { model.apply(EQ.presets[0]) }
        }
    }

    private var scale: some View {
        VStack {
            Text("+12"); Spacer(); Text("0"); Spacer(); Text("−12")
        }
        .font(.system(size: 9)).foregroundStyle(.secondary)
        .frame(width: 26, height: sliderHeight)
    }

    private var curve: some View {
        Canvas { context, size in
            var path = Path()
            for (i, gain) in model.library.eqGains.enumerated() {
                let point = CGPoint(x: (CGFloat(i) + 0.5) * columnWidth,
                                    y: 5 + (size.height - 10) * CGFloat(12 - gain) / 24)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(skin.accent.opacity(0.8)), lineWidth: 2)
        }
        .frame(height: sliderHeight)
        .allowsHitTesting(false)
    }

    private func band(_ i: Int) -> some View {
        let frequency = EQ.frequencies[i]
        let name = frequency >= 1000 ? String(format: "%gk", frequency / 1000) : "\(Int(frequency))"
        return column(name, value: Binding(get: { Double(model.library.eqGains[i]) }, set: { value in
            var gains = model.library.eqGains
            gains[i] = Float(value)
            model.setEQ(gains: gains, enabled: true)
        }))
    }

    private func column(_ name: String, value: Binding<Double>) -> some View {
        VStack(spacing: 4) {
            VerticalSlider(value: value, accent: skin.accent)
                .frame(width: columnWidth, height: sliderHeight)
                .accessibilityElement()
                .accessibilityLabel("Pasmo \(name)")
                .accessibilityValue("\(Int(value.wrappedValue.rounded())) dB")
                .accessibilityAdjustableAction { direction in
                    value.wrappedValue = min(max(value.wrappedValue + (direction == .increment ? 1 : -1), -12), 12)
                }
                .help(String(format: "%+.1f dB", value.wrappedValue))
            Text(name).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
        .frame(width: columnWidth)
    }

    private var balance: some View {
        HStack {
            Text("Balans   L")
            Slider(value: Binding(get: { Double(model.library.balance) },
                                  set: { model.setBalance(abs($0) < 0.05 ? 0 : Float($0)) }), in: -1...1)
                .frame(width: 200).controlSize(.small)
            Text("P")
        }
        .font(.caption)
    }
}

/// Pionowy suwak -12…+12 dB; dwuklik zeruje.
struct VerticalSlider: View {
    @Binding var value: Double
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let travel = geo.size.height - 10
            let y = 5 + travel * (12 - value) / 24
            let x = geo.size.width / 2
            ZStack {
                Capsule().fill(.quaternary).frame(width: 4).position(x: x, y: geo.size.height / 2)
                Rectangle().fill(accent).frame(width: 4, height: abs(y - geo.size.height / 2))
                    .position(x: x, y: (y + geo.size.height / 2) / 2)
                Capsule().fill(.white).overlay(Capsule().stroke(.black.opacity(0.35)))
                    .frame(width: 16, height: 8).position(x: x, y: y)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                value = min(max(12 - (drag.location.y - 5) / travel * 24, -12), 12)
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = 0 })
        }
    }
}
