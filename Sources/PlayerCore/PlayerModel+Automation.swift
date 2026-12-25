import Foundation

/// Harmonogram, wyłącznik czasowy i scrobbling.
extension PlayerModel {
    /// Głośność faktycznie ustawiona w silniku (wyciszanie przed snem jej nie zapisuje).
    public var outputVolume: Float { engine.volume }

    public func sleep(after seconds: Double?) {
        sleepAt = seconds.map { Date(timeIntervalSinceNow: $0) }
        engine.volume = library.volume
    }

    /// Wołane 10 razy na sekundę.
    func automationTick(now: Date = Date()) {
        if let sleepAt {
            let left = sleepAt.timeIntervalSince(now)
            if left <= 0 {
                self.sleepAt = nil
                stop()
                engine.volume = library.volume
            } else if left < 30 {
                engine.volume = library.volume * Float(left / 30)
            }
        }
        if let began = fadeInFrom {
            let part = now.timeIntervalSince(began) / 30
            engine.volume = library.volume * Float(min(part, 1))
            if part >= 1 { fadeInFrom = nil }
        }
        if now.timeIntervalSince(alarmsChecked) >= 1 { runAlarms(now: now) }
    }

    public func runAlarms(now: Date = Date(), calendar: Calendar = .current) {
        // Spóźnienie ponad 5 minut (komputer spał) — nie odpalamy po fakcie.
        let from = max(min(alarmsChecked, now), now.addingTimeInterval(-300))
        alarmsChecked = now
        for alarm in library.alarms {
            guard let due = alarm.next(after: from, calendar: calendar), due <= now else { continue }
            if alarm.weekdays.isEmpty, let i = library.alarms.firstIndex(where: { $0.id == alarm.id }) {
                library.alarms[i].enabled = false
            }
            fire(alarm)
        }
    }

    private func fire(_ alarm: Alarm) {
        if alarm.fadeIn, alarm.action == .playlist || alarm.action == .station {
            fadeInFrom = Date()
            engine.volume = 0
        }
        switch alarm.action {
        case .stop: stop()
        case .quit: onQuit()
        case .station:
            guard let station = library.stations.first(where: { $0.id == alarm.target }) else { return }
            recordNextStream = alarm.record
            playStation(station)
        case .playlist:
            guard let index = library.playlists.firstIndex(where: { $0.id == alarm.target }),
                  let first = library.playlists[index].tracks.first else { return }
            stop()
            select(index)
            play(first.id)
        }
    }

    // MARK: Scrobbling

    public func submit(_ listen: Listen) async {
        for service in scrobbler.active {
            var listen = listen
            listen.service = service
            if await scrobbler.send(listen, to: service) == .retry {
                library.scrobbles = Array((library.scrobbles + [listen]).suffix(500))
            }
        }
    }

    /// Ponawia zaległe (np. po przerwie w sieci).
    public func flushScrobbles() async {
        guard !flushing else { return }
        flushing = true
        defer { flushing = false }
        for listen in library.scrobbles {
            guard let service = listen.service else { continue }
            if await scrobbler.send(listen, to: service) != .retry {
                library.scrobbles.removeAll { $0 == listen }
            }
        }
    }
}
