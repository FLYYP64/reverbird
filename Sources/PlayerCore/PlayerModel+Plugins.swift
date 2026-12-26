import AVFoundation

private struct PluginUnavailable: Error {}

extension PlayerModel {
    /// Działająca jednostka włączonej wtyczki (np. do pokazania jej okna).
    public func pluginUnit(_ id: UUID) -> AVAudioUnit? { pluginUnits[id] }

    public func addPlugin(_ info: PluginInfo) async {
        library.plugins.append(Plugin(info))
        await schedulePlugins().value
    }

    public func removePlugin(_ id: UUID) async {
        library.plugins.removeAll { $0.id == id }
        await schedulePlugins().value
    }

    public func movePlugin(_ id: UUID, by step: Int) async {
        guard let i = library.plugins.firstIndex(where: { $0.id == id }),
              library.plugins.indices.contains(i + step) else { return }
        library.plugins.swapAt(i, i + step)
        await schedulePlugins().value
    }

    public func setPlugin(_ id: UUID, enabled: Bool) async {
        guard let i = library.plugins.firstIndex(where: { $0.id == id }) else { return }
        library.plugins[i].enabled = enabled
        await schedulePlugins().value
    }

    public func pluginsReady() async { await pluginTask?.value }

    /// Dopasowuje tor do listy wtyczek; kolejne zmiany czekają na poprzednie.
    @discardableResult
    func schedulePlugins() -> Task<Void, Never> {
        let previous = pluginTask
        let task = Task {
            await previous?.value
            await applyPlugins()
        }
        pluginTask = task
        return task
    }

    private func applyPlugins() async {
        for plugin in library.plugins where plugin.enabled && pluginUnits[plugin.id] == nil {
            trial.insert(plugin.id)
            trialPlayed = 0
            writeTrial()
            do {
                pluginUnits[plugin.id] = try await load(plugin)
            } catch {
                trial.remove(plugin.id)
                writeTrial()
                if let i = library.plugins.firstIndex(where: { $0.id == plugin.id }) { library.plugins[i].enabled = false }
                message = String(localized: "Nie można włączyć wtyczki: \(plugin.name)")
            }
        }
        let wanted = library.plugins.filter(\.enabled).map(\.id)
        for (id, unit) in pluginUnits where !wanted.contains(id) {
            if let i = library.plugins.firstIndex(where: { $0.id == id }) { library.plugins[i].state = Self.state(of: unit) }
            pluginUnits[id] = nil
            trial.remove(id)
        }
        writeTrial()
        engine.setPlugins(wanted.compactMap { pluginUnits[$0] })
    }

    private func load(_ plugin: Plugin) async throws -> AVAudioUnit {
        // Bez tego sprawdzenia system potrafi rzucić wyjątkiem, którego Swift nie złapie.
        guard !AVAudioUnitComponentManager.shared().components(matching: plugin.component).isEmpty
        else { throw PluginUnavailable() }
        let unit = try await AVAudioUnit.instantiate(with: plugin.component, options: [])
        guard engine.accepts(unit) else { throw PluginUnavailable() }
        if let data = plugin.state,
           let state = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            unit.auAudioUnit.fullState = state
        }
        return unit
    }

    static func state(of unit: AVAudioUnit) -> Data? {
        unit.auAudioUnit.fullState.flatMap {
            try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0)
        }
    }

    // MARK: Próba — wtyczka, która wywaliła program, przy starcie jest wyłączona

    private var trialFile: URL { stateFile.deletingPathExtension().appendingPathExtension("trial") }

    private func writeTrial() {
        guard !trial.isEmpty else { return _ = try? FileManager.default.removeItem(at: trialFile) }
        try? FileManager.default.createDirectory(at: trialFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(trial).write(to: trialFile)
    }

    /// Wtyczki zagrały swoje albo program zamyka się normalnie.
    public func endPluginTrial() {
        trial = []
        writeTrial()
    }

    func startPlugins() {
        if let data = try? Data(contentsOf: trialFile), let broken = try? JSONDecoder().decode(Set<UUID>.self, from: data) {
            var names: [String] = []
            for i in library.plugins.indices where broken.contains(library.plugins[i].id) {
                library.plugins[i].enabled = false
                names.append(library.plugins[i].name)
            }
            if !names.isEmpty {
                message = String(localized: "Program przerwał działanie przy włączaniu wtyczek, więc je wyłączono: \(names.joined(separator: ", "))")
            }
            endPluginTrial()
        }
        if library.plugins.contains(where: \.enabled) { schedulePlugins() }
    }
}
