import AppKit
import Combine
import MediaPlayer
import PlayerCore
import SwiftUI

@main
struct ReverbirdApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Reverbird", id: "main") {
            ContentView(model: delegate.model)
                .frame(minWidth: 460, minHeight: 420)
        }
        .defaultSize(width: 520, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Dodaj pliki lub foldery…") { delegate.openFiles() }.keyboardShortcut("o")
                Button("Nowa playlista") { delegate.model.newPlaylist() }.keyboardShortcut("t")
            }
            CommandMenu("Odtwarzanie") {
                EqualizerMenuItem()
                WindowMenuItem(title: "Biblioteka", id: "library", key: "l")
                WindowMenuItem(title: "Radio i podcasty", id: "online", key: "r")
                WindowMenuItem(title: "Harmonogram", id: "schedule", key: "u")
                Menu("Wyłącznik czasowy") {
                    ForEach([15, 30, 45, 60, 90, 120], id: \.self) { minutes in
                        Button("\(minutes) min") { delegate.model.sleep(after: Double(minutes * 60)) }
                    }
                    Button("Po bieżącym utworze") { delegate.model.stopAfterCurrent = true }
                    Button("Wyłącz") { delegate.model.sleep(after: nil); delegate.model.stopAfterCurrent = false }
                }
                Divider()
                Button("Do kolejki / z kolejki") { delegate.model.toggleQueued(delegate.model.selection) }.keyboardShortcut("d")
                Button("Wyczyść kolejkę") { delegate.model.clearQueue() }
                Button("Dodaj zakładkę") { delegate.model.addBookmark() }.keyboardShortcut("b")
                Divider()
                Button("Odtwarzaj / pauza (spacja)") { delegate.model.togglePlay() }.keyboardShortcut("p")
                Button("Stop") { delegate.model.stop() }.keyboardShortcut(".")
                Button("Następny") { delegate.model.next() }.keyboardShortcut(.rightArrow)
                Button("Poprzedni") { delegate.model.previous() }.keyboardShortcut(.leftArrow)
                Divider()
                Button("Przewiń w przód") { delegate.skip(1) }.keyboardShortcut(.rightArrow, modifiers: .option)
                Button("Przewiń w tył") { delegate.skip(-1) }.keyboardShortcut(.leftArrow, modifiers: .option)
                Button("Głośniej") { delegate.model.setVolume(delegate.model.library.volume + 0.05) }.keyboardShortcut(.upArrow)
                Button("Ciszej") { delegate.model.setVolume(delegate.model.library.volume - 0.05) }.keyboardShortcut(.downArrow)
            }
        }

        Window("Dźwięk", id: "sound") {
            SoundView(model: delegate.model)
        }
        .windowResizability(.contentSize)

        Window("Biblioteka", id: "library") {
            LibraryView(model: delegate.model, media: delegate.model.media)
        }
        .defaultSize(width: 900, height: 560)

        Window("Radio i podcasty", id: "online") {
            OnlineView(model: delegate.model)
        }
        .defaultSize(width: 700, height: 540)

        Window("Harmonogram", id: "schedule") {
            ScheduleView(model: delegate.model)
        }
        .windowResizability(.contentSize)

        SwiftUI.Settings {
            SettingsView(model: delegate.model)
        }
    }
}

private struct WindowMenuItem: View {
    let title: LocalizedStringKey
    let id: String
    let key: KeyEquivalent
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) { openWindow(id: id) }.keyboardShortcut(KeyboardShortcut(key))
    }
}

private struct EqualizerMenuItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Korektor i efekty") { openWindow(id: "sound") }.keyboardShortcut("e")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = PlayerModel(stateFile: Library.stateFile(in: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]))
    private var hotkeys: Hotkeys?
    private var watching: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        // Pliki otwierane w działającym programie odbieramy sami: SwiftUI przy każdym takim zdarzeniu
        // zamykał i otwierał okno. Plik, którym program uruchomiono, przyszedł już zwykłą drogą.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(openDocuments(_:reply:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
        setUpMediaKeys()
        model.onQuit = { NSApp.terminate(nil) }
        let hotkeys = Hotkeys(model: model)
        self.hotkeys = hotkeys
        watching = model.$library.map(\.settings.globalHotkeys).removeDuplicates().sink { hotkeys.set(enabled: $0) }
        Task { await model.flushScrobbles() }
        if !model.library.folders.isEmpty { model.rescan() }      // nowe pliki w folderach biblioteki
        // Spacja = pauza, ale nie podczas pisania w polu tekstowym.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.charactersIgnoringModifiers == " ",
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  [String(localized: "Reverbird"), String(localized: "Dźwięk")].contains(NSApp.keyWindow?.title),
                  !(NSApp.keyWindow?.firstResponder is NSText) else { return event }
            self?.model.togglePlay()
            return nil
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let before = model.playlist.tracks.count
        model.add(urls)
        if model.playlist.tracks.count > before { model.play(model.playlist.tracks[before].id) }
    }

    @objc private func openDocuments(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let list = event.paramDescriptor(forKeyword: keyDirectObject)?.coerce(toDescriptorType: typeAEList) else { return }
        let urls = (0..<list.numberOfItems).compactMap { list.atIndex($0 + 1)?.fileURLValue }
        application(NSApp, open: urls)
        showMainWindow()
    }

    // Domyślnie zamknięcie okna nie kończy programu: muzyka gra dalej, ikona zostaje w Docku, kończy ⌘Q.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { model.library.settings.quitOnWindowClose }
    // Kliknięcie ikony w Docku przywraca zamknięte okno (SwiftUI samo tego nie robi).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showMainWindow() }
        return true
    }
    /// Przywraca zamknięte lub zwinięte okno główne. Jeśli w tym uruchomieniu jeszcze nie powstało,
    /// otwiera je pozycją, którą SwiftUI dodaje dla niego w menu „Okno”.
    private func showMainWindow() {
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
            window.makeKeyAndOrderFront(nil)
        } else if let menu = NSApp.windowsMenu {
            menu.update()
            if let i = menu.items.firstIndex(where: { $0.title == "Reverbird" }) { menu.performActionForItem(at: i) }
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        model.cancelYouTube()
        model.endPluginTrial()
        model.save()
    }

    func openFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        if panel.runModal() == .OK { model.add(panel.urls) }
    }

    func skip(_ direction: Int) {
        guard model.current != nil else { return }
        model.seek(to: model.meters.position + Double(direction * model.library.settings.seekStep))
    }

    // MARK: Klawisze multimedialne i Centrum sterowania

    private func setUpMediaKeys() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlayerModel) -> Void) {
            command.addTarget { [weak self] _ in
                DispatchQueue.main.async { if let model = self?.model { action(model) } }
                return .success
            }
        }
        on(center.togglePlayPauseCommand) { $0.togglePlay() }
        on(center.playCommand) { if !$0.isPlaying { $0.togglePlay() } }
        on(center.pauseCommand) { if $0.isPlaying { $0.togglePlay() } }
        on(center.stopCommand) { $0.stop() }
        on(center.nextTrackCommand) { $0.next() }
        on(center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            DispatchQueue.main.async { self?.model.seek(to: time) }
            return .success
        }
        model.onChange = { [weak self] in self?.updateNowPlaying() }
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let track = model.current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: model.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: model.meters.position,
            MPNowPlayingInfoPropertyPlaybackRate: model.isPlaying ? model.rate : 0,
        ]
        if let data = model.artwork, let image = NSImage(data: data) {
            info[MPMediaItemPropertyArtwork] = Self.artwork(image)
        }
        center.nowPlayingInfo = info
        center.playbackState = model.isPlaying ? .playing : .paused
    }

    // System woła ten blok spoza głównego wątku.
    private nonisolated static func artwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
