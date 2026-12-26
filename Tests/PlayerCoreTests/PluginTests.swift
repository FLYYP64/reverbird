import AVFoundation
import Testing
@testable import PlayerCore

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func apple(_ name: String) throws -> PluginInfo {
    try #require(PluginInfo.installed().first { $0.name == name && $0.maker == "Apple" })
}

@MainActor private func model(_ file: URL) -> PlayerModel {
    let m = PlayerModel(stateFile: file)
    m.setVolume(0)
    return m
}

@Test func installedEffectsIncludeApplesButNotOurOwn() throws {
    _ = try apple("AUDelay")
    #expect(!PluginInfo.installed().contains { $0.subtype == FXUnit.id.componentSubType })
}

@MainActor @Test func addedPluginsSitAfterTheEqualizerInListOrder() async throws {
    let m = model(try folder().appendingPathComponent("library.json"))
    await m.addPlugin(try apple("AUDelay"))
    await m.addPlugin(try apple("AULowpass"))
    let ids = m.library.plugins.map(\.id)
    let delay = try #require(m.pluginUnit(ids[0])), lowpass = try #require(m.pluginUnit(ids[1]))
    #expect(m.engine.pluginPath == [delay, lowpass])
    await m.movePlugin(ids[1], by: -1)
    #expect(m.engine.pluginPath == [lowpass, delay])
    await m.setPlugin(ids[1], enabled: false)
    #expect(m.engine.pluginPath == [delay])
    #expect(m.pluginUnit(ids[1]) == nil)
    await m.removePlugin(ids[0])
    #expect(m.engine.pluginPath == [])
    #expect(m.library.plugins.map(\.name) == ["AULowpass"])
}

@MainActor @Test func pluginSettingsSurviveDisablingAndRestart() async throws {
    let file = try folder().appendingPathComponent("library.json")
    let m = model(file)
    await m.addPlugin(try apple("AULowpass"))
    let id = m.library.plugins[0].id
    func cutoff(_ m: PlayerModel) throws -> AUParameter {
        try #require(m.pluginUnit(id)?.auAudioUnit.parameterTree?.allParameters.first)
    }
    try cutoff(m).value = 1234
    await m.setPlugin(id, enabled: false)
    await m.setPlugin(id, enabled: true)
    #expect(abs(try cutoff(m).value - 1234) < 1)
    try cutoff(m).value = 2345
    m.save()
    m.endPluginTrial()
    let again = model(file)
    await again.pluginsReady()
    #expect(abs(try cutoff(again).value - 2345) < 1)
}

@MainActor @Test func changingPluginsDoesNotStopTheMusic() async throws {
    let m = model(try folder().appendingPathComponent("library.json"))
    m.add([try toneFile(5)])
    m.play(m.playlist.tracks[0].id)
    try await Task.sleep(for: .milliseconds(500))
    await m.addPlugin(try apple("AUDelay"))
    let before = m.engine.position
    try await Task.sleep(for: .milliseconds(500))
    #expect(m.isPlaying)
    #expect(before > 0.3)                       // nie zaczął od początku
    #expect(m.engine.position > before + 0.3)   // i gra dalej
    m.stop()
}

@MainActor @Test func missingPluginStaysListedButOff() async throws {
    let file = try folder().appendingPathComponent("library.json")
    var library = Library()
    library.plugins = [Plugin(PluginInfo(type: kAudioUnitType_Effect, subtype: 1, manufacturer: 2,
                                         name: "Nieobecna", maker: "Ktoś"))]
    try library.save(to: file)
    let m = model(file)
    await m.pluginsReady()
    #expect(m.library.plugins.map(\.enabled) == [false])
    #expect(m.message?.contains("Nieobecna") == true)
}

@MainActor @Test func pluginThatKilledTheAppComesBackOff() async throws {
    let file = try folder().appendingPathComponent("library.json")
    let m = model(file)
    await m.addPlugin(try apple("AUDelay"))
    m.save()                                    // próba trwa: nic nie zagrało, więc jak po awarii
    let crashed = model(file)
    await crashed.pluginsReady()
    #expect(crashed.library.plugins.map(\.enabled) == [false])
    #expect(crashed.message?.contains("AUDelay") == true)
}

@MainActor @Test func quittingNormallyEndsTheTrial() async throws {
    let file = try folder().appendingPathComponent("library.json")
    let m = model(file)
    await m.addPlugin(try apple("AUDelay"))
    m.save()
    m.endPluginTrial()
    let again = model(file)
    await again.pluginsReady()
    #expect(again.library.plugins.map(\.enabled) == [true])
}
