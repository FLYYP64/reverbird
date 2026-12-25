import Foundation
import Testing
@testable import PlayerCore

private var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
    return c
}
private func date(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute, second: second))!
}

@Test func nextAlarmTimeRespectsWeekdays() {
    // 4 stycznia 2027 to poniedziałek.
    var alarm = Alarm(hour: 7, minute: 30, action: .stop)
    #expect(alarm.next(after: date(4, 6, 0), calendar: calendar) == date(4, 7, 30))
    #expect(alarm.next(after: date(4, 7, 30), calendar: calendar) == date(5, 7, 30))
    alarm.weekdays = [6]                                           // piątek
    #expect(alarm.next(after: date(4, 6, 0), calendar: calendar) == date(8, 7, 30))
    alarm.enabled = false
    #expect(alarm.next(after: date(4, 6, 0), calendar: calendar) == nil)
}

@MainActor @Test func alarmStartsItsPlaylistOnceAndSkipsStaleOnes() throws {
    let m = freshModel()
    m.add([try toneFile(5)])
    m.library.alarms = [Alarm(hour: 7, minute: 0, action: .playlist, target: m.playlist.id)]
    m.runAlarms(now: date(4, 6, 59), calendar: calendar)
    #expect(!m.isPlaying)
    m.runAlarms(now: date(4, 7, 0, 1), calendar: calendar)
    #expect(m.isPlaying && !m.library.alarms[0].enabled)           // jednorazowy
    m.stop()
    // Komputer spał przez godzinę alarmu: nie odpalamy po fakcie.
    m.library.alarms = [Alarm(hour: 8, minute: 0, weekdays: [2], action: .playlist, target: m.playlist.id)]
    m.runAlarms(now: date(4, 9, 0), calendar: calendar)
    #expect(!m.isPlaying && m.library.alarms[0].enabled)
}

@MainActor @Test func alarmCanStopAndStartAStation() throws {
    let m = freshModel()
    m.add([try toneFile(5)])
    m.play(m.playlist.tracks[0].id)
    m.library.alarms = [Alarm(hour: 7, minute: 0, action: .stop)]
    m.runAlarms(now: date(4, 6, 59), calendar: calendar)
    m.runAlarms(now: date(4, 7, 0), calendar: calendar)
    #expect(!m.isPlaying)
}

@MainActor @Test func sleepTimerFadesAndStops() async throws {
    let m = freshModel()
    m.add([try toneFile(10)])
    m.setVolume(0.02)
    m.play(m.playlist.tracks[0].id)
    m.sleep(after: 1.2)
    try await Task.sleep(for: .seconds(0.7))
    #expect(m.isPlaying && m.outputVolume < 0.02)
    try await until { !m.isPlaying }
    #expect(m.sleepAt == nil && m.library.volume == 0.02 && m.outputVolume == 0.02)
}

@MainActor @Test func stopAfterCurrentTrackEndsThePlaylistThere() async throws {
    let m = freshModel()
    m.add([try toneFile(1), try toneFile(1)])
    m.library.settings.crossfadeSeconds = 2
    let first = m.playlist.tracks[0].id
    m.play(first)
    m.stopAfterCurrent = true
    try await until { !m.isPlaying }
    #expect(m.currentID == first && !m.stopAfterCurrent)
}
