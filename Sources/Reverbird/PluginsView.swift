import AVFoundation
import CoreAudioKit
import PlayerCore
import SwiftUI

private final class InstalledPlugins: ObservableObject {
    let byMaker = Dictionary(grouping: PluginInfo.installed(), by: \.maker).sorted { $0.key < $1.key }
}

/// Strona ustawień „Wtyczki”.
struct PluginsView: View {
    @ObservedObject var model: PlayerModel
    @StateObject private var installed = InstalledPlugins()

    var body: some View {
        if model.library.plugins.isEmpty { Text("Brak wtyczek.").foregroundStyle(.secondary) }
        ForEach(Array(model.library.plugins.enumerated()), id: \.element.id) { index, plugin in
            HStack {
                Toggle(isOn: Binding(get: { plugin.enabled }, set: { on in
                    if !on { PluginWindows.shared.close(plugin.id) }
                    Task { await model.setPlugin(plugin.id, enabled: on) }
                })) { Text(verbatim: plugin.name) }
                    .toggleStyle(.checkbox)
                Spacer()
                icon("slider.horizontal.3", "Pokaż okno", disabled: !plugin.enabled) {
                    PluginWindows.shared.show(plugin, model: model)
                }
                icon("chevron.up", "Wyżej", disabled: index == 0) {
                    Task { await model.movePlugin(plugin.id, by: -1) }
                }
                icon("chevron.down", "Niżej", disabled: index == model.library.plugins.count - 1) {
                    Task { await model.movePlugin(plugin.id, by: 1) }
                }
                icon("trash", "Usuń", disabled: false) {
                    PluginWindows.shared.close(plugin.id)
                    Task { await model.removePlugin(plugin.id) }
                }
            }
        }
        Menu("Dodaj wtyczkę") {
            ForEach(installed.byMaker, id: \.key) { maker, plugins in
                Menu(maker) {
                    ForEach(plugins) { info in
                        Button(info.name) { Task { await model.addPlugin(info) } }
                    }
                }
            }
        }
        Text("Efekty Audio Unit działają po korektorze, w kolejności z listy.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func icon(_ name: String, _ help: LocalizedStringKey, disabled: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name) }
            .buttonStyle(.borderless).help(help).accessibilityLabel(Text(help)).disabled(disabled)
    }
}

/// Okna wtyczek: ich własny widok, a gdy go nie mają — ogólne pokrętła systemu.
@MainActor
final class PluginWindows: NSObject, NSWindowDelegate {
    static let shared = PluginWindows()
    private var windows: [UUID: (window: NSWindow, unit: AVAudioUnit)] = [:]
    private weak var model: PlayerModel?

    func show(_ plugin: Plugin, model: PlayerModel) {
        self.model = model
        guard let unit = model.pluginUnit(plugin.id) else { return }
        if let open = windows[plugin.id], open.unit === unit { return open.window.makeKeyAndOrderFront(nil) }
        close(plugin.id)
        unit.auAudioUnit.requestViewController { controller in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.open(plugin, unit, controller ?? Self.generic(unit))
                }
            }
        }
    }

    func close(_ id: UUID) { windows[id]?.window.close() }

    private func open(_ plugin: Plugin, _ unit: AVAudioUnit, _ controller: NSViewController) {
        guard model?.pluginUnit(plugin.id) === unit, windows[plugin.id] == nil else { return }
        let window = NSWindow(contentViewController: controller)
        window.title = plugin.name
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows[plugin.id] = (window, unit)
    }

    private static func generic(_ unit: AVAudioUnit) -> NSViewController {
        let view = AUGenericView(audioUnit: unit.audioUnit)
        view.showsExpertParameters = true
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        scroll.hasVerticalScroller = true
        scroll.documentView = view
        let controller = NSViewController()
        controller.view = scroll
        return controller
    }

    func windowWillClose(_ notification: Notification) {
        model?.save()      // ustawienia z pokręteł
        windows = windows.filter { $0.value.window !== notification.object as? NSWindow }
    }
}
