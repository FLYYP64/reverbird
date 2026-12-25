import Foundation

/// Pozycja harmonogramu: o godzinie włącz muzykę, zatrzymaj albo zamknij program.
public struct Alarm: Codable, Identifiable, Equatable, Sendable {
    public enum Action: String, Codable, CaseIterable, Sendable { case playlist, station, stop, quit }

    public var id = UUID()
    public var enabled = true
    public var hour: Int
    public var minute: Int
    public var weekdays: Set<Int>          // 1 = niedziela (jak w Calendar); pusto = jeden raz
    public var action: Action
    public var target: UUID?               // playlista albo stacja
    public var record = false              // nagrywaj stację
    public var fadeIn = false              // budzenie stopniowo

    public init(hour: Int, minute: Int, weekdays: Set<Int> = [], action: Action, target: UUID? = nil) {
        (self.hour, self.minute, self.weekdays, self.action, self.target) = (hour, minute, weekdays, action, target)
    }

    public func next(after date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        let days: [Int?] = weekdays.isEmpty ? [nil] : weekdays.map { $0 }
        return days.compactMap { day in
            calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: day),
                              matchingPolicy: .nextTime)
        }.min()
    }
}
